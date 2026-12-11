# A change only adds, and each process shares what did not change

> **Status (2026-12-11): approved. Step 0, a measure, is done. The probes 1a and 1b run, on the
> word of the owner. No other step started, and each step starts on the word of the owner.** On
> 2026-12-11 the owner answered "Yes" to the question "Do you want me to start probe 1a now, and
> at the same time build the Julia of probe 1b in a new folder of its own?". The work is on the
> branch `copy-parent` of this repository, in the worktree `CompilerServer.jl-copy-parent`, and
> on the local branch `gc-freeze` of our Julia, in the folder `julia-gc-freeze`. The owner
> approved the plan on 2026-12-10: "I approve
> the plan, commit and push but don't start yet". The owner asked for the plan on
> 2026-12-10: "Yes, let's make a plan for this whole thing, write up everything we have. A small
> modification in Julia is fine too." And then: "The plan should be about the whole sessions
> goals". So the subject is the goal of the whole discussion of 2026-12-10: the idea "immutable
> code" of the owner on top of the program database and the compiler server, and the cycle of an
> agent that it gives. The assistant reads the plan as the plan of the long-term design of
> 2026-12-01 for the side of the agent. That design says that a plan comes after its five
> proofs, on the word of the owner.

## 1. The goal

The owner, 2026-12-10: "the point of all of this program database and incremental compiler
server is more efficient use of resources and shortening the development cycle."

The owner, 2026-12-01, requirement 1 of the long-term design: "the development cycle of the
agents working in worktrees concurrently must be cheap and fast, so writing code, running
probes, running tests, etc. in a cycle should not take a lot of time and memory to speed up
development process".

The owner, 2026-12-10, on the resources: "share as much memory as possible, because often tests
by agents wait for each other due to memory budget, to avoid oom." And: "Disk space is cheap,
memory is limited and should be shared."

### 1.1 Where the resources go today

- **The machine time of a change is the tests.** `tool/development-cycle report` of
  projectured-julia, for the 14 days before 2026-12-10, 53 changes, the sum of the time of all
  changes: test 120 h 48 min (20 %), a command that mostly waits for a job 98 h 19 min (16 %),
  build 3 h 00 min (0 %), the agent 16 h 49 min (3 %), the wait for an approval 320 h 20 min
  (52 %), no record 50 h 01 min (8 %).
- **The time of a test is a compile of code that the edit did not change.** 97 % of the time of
  a fast part of the platform suite is compile time: 5,655 s of 5,801 s for 297 parts, each in
  a copy of one process (P1 of the long-term design, 2026-12-01, stock Julia 1.13.1).
- **The tests of the agents wait for memory.** A worker of a test session is a process of its
  own. It holds 404 MB after the load of the kernel test package and 865 MB after the load of
  the platform test package (P1), and then the code that it compiles. A test session starts
  with a limit of 8 GB.

### 1.2 The measures of the goal

Each step of the plan is judged by these three measures, before and after.

| Measure | Today |
|---|---|
| The time from an edit to the result of one test part | 3 to 5 s for a request to an open test session, when the workers hold the code; about 2.5 minutes more when a worker loads again after a change in a low package; 103.5 s from the image of the compiler server (2026-12-08) |
| The memory that one more agent costs the machine | a test session with a limit of 8 GB; each worker has 404 to 865 MB after its load, and its compiled code, alone |
| The machine time of the tests and of the waits for a job | 120 h 48 min and 98 h 19 min in 14 days, for 53 changes |

## 2. The idea, and what is decided

### 2.1 The long-term design of 2026-12-01

The design is section 12 of
`plan/pending/an-agent-gets-a-cheap-cycle-and-a-user-gets-a-fast-application.md` in
projectured-julia. The owner sees the whole as "a big reactive computation system, which is
driven by changes in the source code of worktrees". In short:

- **Two things are stored.** A value is data that never changes, and its name is the hash of
  its content. An answer is a question, the answers that it read, and the name of its value.
- **The rule of reuse.** An answer is valid when each answer that it read has the same name as
  before. So a change stops where it changes nothing, and each worktree shares each value.
- **The decisions that this plan stands on:**

| Decision | In short |
|---|---|
| 1 | The grain of a stored definition is one top-level form |
| 4 | A definition names a different thing by its name. Each thing has a slot. A program is a map from each slot to its definition. A meaning is asked, not stored |
| 5 | Typed code is one answer for one method with one tuple of argument types. A caller reads a summary of a callee. A process asks at the first call. One compiler serves each process |
| 6 | A process that runs code has one program for its life. One loaded program for each worktree in use. A probe or a test is a copy of the loaded program of its worktree. A process follows a change only when it is asked to |
| 7 | One store for each machine. A value never changes. A value leaves by a size limit, and a pin holds what must stay. A stored value is mapped, not copied |
| 8 | Stock Julia does each step of a compiler. A change inside Julia is a new entry or a hook. Each definition is saved as its lowered form |
| 9 | The outside packages and Julia are the given base |
| 10 | A worktree is read when a goal is asked |
| 11 | One system process for each machine. A loaded program never changes its tree: a change makes a new loaded program from a copy of the nearest one. Each loaded program and each run has a limit of memory and of cores |
| 12 | One Julia runs the tests and the application |

The five proofs P1 to P5 of the design are done (section 3.2).

### 2.2 The idea: immutable code

The owner (2026-12-10) gave the idea as a direction: "Don't take anything as a strict
requirement, only as a direction I would like to go." Its parts, in the words of the owner:

- "Any change to the codebase is append only, so no code is ever changed, only a new code can
  be added."
- "each function has a separate age which is incremented each time a method is modified. Same
  goes for structs."
- "The specific methods of specific function versions call specific versions of other
  functions."
- "The database have two forms, binary and source. The source goes into git, the binary can be
  saved to file. One can still be turned into the other."
- "The compiler server compiles any code without modifying its own environment because all
  source code only contains definitions."
- "The individual worktrees have specific versions of the source code which the agents work
  on."
- "The incremental changes can be compiled incrementally, and the running processes can be
  updated incrementally both in terms of code and in memory data structures."
- "Unused immutable code is garbage collected when it gets old and nothing refers to it
  anymore. For this purpose the codebase keeps a list of entry points".

### 2.3 A process runs one version of each function

The one part of the idea that the design of 2026-12-01 does not have is a caller that stores
the version of its callee. Then two versions of one function can run in one program. The
assistant showed the price of that in Julia:

- The world age of Julia is one counter for a process. An age for each function needs a new
  function object for each version, or a change of the dispatch of Julia.
- A function of an outside package has one method table, with one live method for a signature.
- A new version of a struct is a new type. On our Julia (1.14.0-beta2.37), after a second
  `struct A`, an old value keeps the old type, and an old method gives a `MethodError` for a
  new value.
- One source tree can not hold two definitions of one signature in one module.
- A counter as the age gives the same age to two different edits in two worktrees. So the
  identity of a version must be the hash of its content.

The owner then set this part aside: "Wait, maybe I was overcomplicating this, no need to have
two versions of the same function in one process, they are only present is the program database
as the program is being modified".

With that, the idea is the design of 2026-12-01 and four points (2.4). The picture:

| slot | `main` | agent A | agent B |
|---|---|---|---|
| `helper(x)` | h1 | h2 | h1 |
| `greet(x::Int)` | g1 | g1 | g3 |
| `show_all(v)` | s1 | s1 | s1 |

- The database holds five definitions, each one time: h1, h2, g1, g3, s1.
- A column is a program: one version for each slot. A process runs one column.
- An edit adds one definition and one column. Nothing changes in place.
- h1 leaves the database when it is old and no entry point names a column with h1.

| Part of the idea | Where the design has it |
|---|---|
| Code is never changed, only added | decision 7 |
| A worktree has specific versions | decision 4 |
| The server compiles each version and stores the result | decisions 5 and 7. The store of this package holds many versions of one function today |
| The source only declares | the plans of the sources (2.7) |
| Garbage collection from entry points | decision 7, the pins. A first form exists: the cleanup removes a compiled part that no product names |
| A process follows a change | decision 6, rule 5. No design |

### 2.4 The four points that the idea adds

The owner agreed the four points (2026-12-10: "Basically, I think I agree with your simpler 1-4
points, right?"). Their state after the discussion:

1. **A history for each slot.** It follows from "append only". The identity of a version is the
   hash of its content, and the age is a label on one line of history.
2. **A caller records the version that it was accepted against,** and the program still runs
   one version. It is the low-cost form of the explicit rebind. The program runs without it.
3. **The update of a live process.** No design, no measure. The owner agreed that only the
   application of the user needs the update of its data in memory, and that an agent gets a new
   process from a copy of the loaded program (O3).
4. **Two forms.** Git holds the `.jl` files. The binary form that prints back to source is the
   linked document, which has no plan. The lowered forms are a cache for speed, and they do not
   give the text back.

The assistant then judged the idea by the requirements R1 to R36 and proposed to leave four
things out of the work, because they serve no goal of speed or memory: point 2, the age as a
label, the linked document, and point 3 (R14, tier 3). The answer of the owner to that message
was "This looks good." They are in section 11.

### 2.5 The cycle of an agent, as the owner sees it

The owner (2026-12-10): "The agent starts in a new worktree. The worktree checkout is around a
second. The worktree process starts in a few seconds because everything is already compiled in
main where it branches. The agent edits, only need code is added, no existing agents or written
parts are affected. The agent requests to start a test, the test needs a new process with the
changes. The new process will be forked from the worktree process. The worktree process needs
the new definitions first. The compiler server process compiles the new definitions, loads and
shares the memory possibly in second. The worktree process maps the shared memory in
milliseconds, now it's up to date. The test process forks in milliseconds and executes the
test. The test takes whatever time it needs. The test process exits. The agent reads the
result. The development cycle restarts. The test needs to be incremental, so only the part that
changed gets tested."

The shape holds. The assistant named one step that is not in it and four smaller points:

- **The step that is not there: the code that the test calls.** A copy compiles what its part
  calls, and it loses that code at its exit. So "everything is already compiled in main" must
  include the code that each test calls, and that code must be in the process of the worktree
  before the copy.
- **Who compiles.** The inference of Julia reads the live objects of the program in its own
  process. So inference for a worktree runs in the process of the worktree or in a copy of it.
  Only LLVM can run in one shared process.
- **"Maps the shared memory."** A definition is not mapped: the process evaluates the stored
  lowered forms (2,000 small methods took 95 ms). Machine code from the store is memory of the
  process alone today. The sharing comes from the `fork`: a test process shares the pages of
  the process of its worktree, which shares those of `main`.
- **"In seconds" for a low edit.** For a leaf function, yes. For one kernel commit, Julia ended
  the typed code of 41,164 callers, and more than 99.9 % of them got equal typed code again
  (P5). To skip the equal ones, the system needs a record of which bodies each caller copied.
  That record is not built. Without it, the whole cone took 48 s of inference and 420 to 630 s
  of compile.
- **The selection of the tests.** A new method can change a part that never ran it. So the
  selection must come from what a part read, with the question "which methods match this call".

### 2.6 Memory is shared, and disk is cheap

The owner (2026-12-10): "Agreed, share as much memory as possible, because often tests by
agents wait for each other due to memory budget, to avoid oom. Also, tests should load only
what is needed not everything, but it must be fast because all packages are only definitions,
there's nothing to run and it can be cached. Disk space is cheap, memory is limited and should
be shared."

The three ways for a test process to get its definitions, with the numbers of that day:

| Way | Start | Memory of its own |
|---|---|---|
| A copy of a process that holds all | 6 to 33 ms | only what it writes |
| A start from one image of all | 0.62 s | 1.56 GB resident; nobody measured how much of it two processes share |
| A load of only its packages from stored lowered forms | 2.5 s for the 4 kernel packages, 37 to 44 s for all 124 (P3) | all its definitions: 865 MB after the load of the platform test package (P1, from package files) |

With a copy, "only what is needed" holds at the grain of a memory page, and no load runs. The
owner (2026-12-10): "I agree and I think the copy is best and it can be made even less than
that memory but we should measure first what is written to after a copy and whether if we can
avoid that, like gc on certain objects."

### 2.7 The sources only declare

The owner asked on 2026-12-10 what the sources must change so that the incremental compile
gets simple and always succeeds. The answers of the owner are in section 13 of the long-term
design: a table that parts fill is a method for each part; no global state; the outside
packages are the base; a global value that holds only data has a type that can not change; the
code stays in git. The plans are `the-top-level-of-the-sources-only-declares.md` in
projectured-julia and in omnet-julia. Their steps 1 to 4 are on `main`. The session "program
database" does this work.

The idea needs this: "The compiler server compiles any code without modifying its own
environment because all source code only contains definitions."

### 2.8 What the owner decided on 2026-12-10

Each row is an explicit answer of the owner. The quotes are in the sections above.

| | Decision |
|---|---|
| O1 | A process runs one version of each function. The versions exist only in the program database |
| O2 | The idea is the long-term design of 2026-12-01 and the four points of 2.4 |
| O3 | Only the application of the user needs the update of its data in memory. An agent gets a new process from a copy of the loaded program ("Agreed.") |
| O4 | The compiled code of the tests is in the parent before the copy, so that each copy shares it; code from the store at the first call is for the rest ("Agreed, share as much memory as possible") |
| O5 | The copy is the way that a test loads only what it needs ("I agree and I think the copy is best") |
| O6 | Measure first what a copy writes and what can be avoided. Done: step 0 |
| O7 | Disk is cheap. Memory is limited and must be shared |
| O8 | A small change of Julia is allowed ("A small modification in Julia is fine too.") |
| O9 | The plan is about the goals of the whole session |

## 3. What exists, and what is measured

### 3.1 What exists today

- **The test session of a worktree** (projectured-julia, `tool/run-tests.jl --stay`). Its
  workers hold the test packages and follow an edit with Revise. Each worker is a process of
  its own.
- **The worktree with a depot** (`tool/julia-worktree`). The depot holds the compiled files of
  `main`, so only the packages that the branch changes compile.
- **The compiler server** (this package): the store of compiled parts by the hash of their
  content, with many versions of one function; the loaded program and the apply of an edit;
  the trial of an edit in a copy of the process by `fork` (`rc_in_fork`); the image and the
  file of changes; the verb `run`.
- **Our Julia:** the branch `compiler-server-1.14`, 37 commits on `v1.14.0-beta2`. The tests of
  projectured run on it since 2026-12-08.
- **The recorded calls** of compile ahead (`documentation/design/compile-ahead.md` of
  projectured-julia): one list for each test package. The two largest test packages have none.
- **The cycle report** (`tool/development-cycle`), with a guard that runs each day.

### 3.2 The measures before this plan

| Measure | Result | Source |
|---|---|---|
| The fast parts in a copy | all 383 fast parts of the kernel suite (86) and of the platform suite (297) gave their results in a copy, with one thread | P1, 2026-12-01, stock 1.13.1 |
| The process after the load | 404 MB (kernel test package), 865 MB (platform test package) | P1 |
| The `fork` | 5.7 ms and 12.7 ms median; 32 to 33 ms for a process that holds projectured | P1; the compiler server session, 2026-12-01 |
| What a copy wrote | median 50 MB (kernel; its test image held recorded calls, so the copies compiled 27 s of 163 s) and 271 MB (platform) | P1 |
| Compile work in copies | a plain run shares compiled code between parts; copies compile 2.5 times as much | P1 |
| Our tests on the fixed point of Julia | green | P2 |
| Lowered forms | 229 MB for 124 packages; a load in 37 to 44 s against 199 to 205 s from text | P3 |
| A piece of machine code from the store | 0.22 ms at the start, 0.49 ms at a first call, against 1.35 ms for a compile, on the small test project; the question at the first call needs no change of Julia | P4 |
| A low edit | one kernel commit ended the typed code of 41,164 callers; more than 99.9 % got equal typed code again | P5 |
| The check of a tree | the size and the time of 1,983 Julia files in 0.01 s; a read and a hash of all in 0.23 s | decision 10, 2026-12-01 |
| A start from the image of all test packages | 0.62 s with 1.56 GB resident; from an edit of `Base.show(::IO, ::ReactiveCell)` to the result of one part 103.5 s, of which one open fault takes 71.1 s and the part 3.0 s | 2026-12-08 |
| The image with all tests and their recorded calls | does not link: 177,745 functions, and an image needs its code and its global slots inside 2 GiB | 2026-12-08 |
| Real edits with the compiler server | 54 edits: 9 need a whole image (17 % of the edits, 57 % of the build time); a file of changes takes 8 to 9 s on projectured | 2026-12-10, before the plans of the sources |

### 3.3 Step 0: what a copy writes (2026-12-10)

The study, with the method, each table and each part, is
[documentation/study/copy-writes/README.md](../../documentation/study/copy-writes/README.md).
The probe, its report and the record of the run are beside it.

The setup: projectured-julia at `2503bd377` in a worktree, so no package image holds recorded
calls and each process compiles what it uses. Our Julia at `62c0006b64`. One thread. 30 fast
parts of the kernel suite, and a sample of 10 fast parts of the platform suite. Each number is
the memory that one copy has alone when its part ends (`Private_Dirty`).

| Case | Kernel, 30 parts: median (mean, largest) | Platform, 10 parts: median (mean, largest) |
|---|---|---|
| The copy runs nothing | 0.2 MB | 0.2 MB |
| The copy compiles what it needs | 205 to 225 MB (226 to 236, 715) | 567 MB (544, 1,049) |
| Code in the parent; the parent takes no care | 5.9 MB (35.5, 186) | 6.8 MB (97.1, 516) |
| Code in the parent; the parent collects before the copy | 15.9 MB (29.3, 163) | 12.6 MB (29.1, 139) |
| The same, and the copy has no automatic full collection | 5.1 MB (23.0, 157) | 6.9 MB (24.4, 139) |

"Code in the parent" means here: a middle process ran the part one time, and then made the
copies.

- **Time.** The 30 kernel parts take 128 to 210 s in copies that compile (118 to 198 s of that
  is compile), and 6.2 to 6.4 s with the code in the parent. The 10 platform parts take 202 s
  and 1.8 to 2.2 s.
- **The sums.** 30 kernel copies that compile: 6,780 to 7,069 MB. With the code in the parent:
  1,065 MB (no care), 878 MB (the parent collects), 690 MB (and no automatic full collection).
- **14 of the 30 kernel parts** need at most 1.5 MB in the last case.
- **Where the memory goes when the copy compiles** (30 kernel copies, 6,780 MB): the heap of
  the small Julia objects 3,044 MB (45 %), the heap of the C code with the work memory of LLVM
  3,079 MB (45 %), other memory with no file 389 MB (6 %), pages of the package images 249 MB
  (4 %), the new machine code 13 MB (0.2 %). So the cost is the work of the compiler, not the
  code.

What stays with the code in the parent (30 kernel copies, in MB):

| Cause | No care (1,065) | The parent collects (878) | And no automatic full collection (690) |
|---|---|---|---|
| The collector writes a pool page again, with equal content | 197 | 264 | 216 |
| Only header bits of old objects change | 239 | 0.3 | 0.3 |
| A new object goes into a free cell of a page of the parent | 342 | 233 | 233 |
| A field of an old object changes | 39 | 2.2 | 2.2 |
| The heap of the C code | 216 | 336 | 210 |
| Other memory, image pages, stack, libraries | 32 | 43 | 29 |

- **A full collection in a copy copies the pool heap of the parent.** It clears the mark bit in
  the header of each live old object, and the next mark sets it again. The bytes are equal at
  the end, and each page is then a page of the copy: 76 MB for the kernel parent, 88 MB for the
  platform parent.
- **A quick collection** costs 18 to 20 MB of pool pages with equal content, when the parent
  collected before. The cause is not examined.
- **A test writes almost nothing into the objects of the parent:** a mean of 261 words into
  heap objects and 13 words into image objects for each kernel part. So the loaded program is
  read-only in practice for a test.

Which write can be avoided:

| Write of a copy | Share | Way to avoid it | Change of Julia |
|---|---|---|---|
| The work of the compiler | 85 % to 90 % of a kernel copy that compiles | the parent holds the compiled code before the copy | no |
| Header bits of old objects | 22 % of the rest, when the parent takes no care | the parent runs one full and two quick collections before the copy | no |
| Equal pages, by an automatic full collection | a part of the 18 % to 31 % of the rest | the copy calls `jl_gc_enable_auto_full_collection(0)` | no |
| Equal pages, by `GC.gc()` in a test and by a quick collection | the other part | the collector of a copy leaves each object of the parent alone | yes |
| A new object in a free cell of a page of the parent | 26 % to 34 % of the rest; about 60 % of these bytes are new content | a new object goes to a new page | yes |
| Fields of old objects, image objects | 0.6 % of the rest | nothing to gain | |
| The heap of the C code | 20 % to 38 % of the rest | not examined | |

## 4. The target

### 4.1 The cycle

| The cycle of the owner | How | State today | Step |
|---|---|---|---|
| "The agent starts in a new worktree" | a checkout | exists | |
| "The worktree process starts in a few seconds because everything is already compiled in main" | the process of the worktree is a copy of the base process, which holds the loaded program of `main` and the compiled code of its tests | the `fork` takes 32 to 33 ms; no base process exists; a worktree loads its packages itself | 2 |
| "The agent edits, only need code is added" | the edit adds definitions to the database, and a program for the worktree | the store holds compiled parts, and no definitions and no programs | 3 |
| "The worktree process needs the new definitions first" | a copy of the process takes the slots that differ, and is the parent from then | Revise in each worker; the apply of this package with a trial | 3 |
| "The compiler server process compiles the new definitions" | inference in the process of the worktree, for the functions that the edit reaches; each other result comes from the store | a stored part saves only the work of LLVM; each process infers again; a copy compiles alone | 4 |
| "The test process forks in milliseconds and executes the test" | a copy of the process of the worktree, which holds the code | each worker is a process of its own | 1 |
| "only the part that changed gets tested" | the parts that the change reaches | the suite of each changed package | 5 |

### 4.2 The same rule at three levels

The idea says: "no code is ever changed, only a new code can be added". The plan uses this
rule at three levels, and each level gives the sharing of that level.

| Level | What never changes | What a change adds | Who shares | Step |
|---|---|---|---|---|
| The definitions | a stored definition, with the hash of its content as its name | one definition for each edited form, and one program | each worktree and each agent | 3 |
| The compiled results | typed code and machine code, stored with what they read | the results of the functions whose typed code differs | each process of the machine | 4 |
| The memory of a process | the objects of a loaded program | the objects of a copy, on pages of the copy | the base, each process of a worktree, each test | 1, 2 |

Step 0 supports the third level: a test almost never writes into the objects of its parent.

### 4.3 The memory

- The base process holds the packages, the tests of `main` and their compiled code. The machine
  has this memory one time.
- The process of a worktree has alone what it writes after its copy: its difference.
- A test process has alone what it writes.
- So the budget of the machine must count, for each process, the memory that the process has
  alone, and not its resident size.

## 5. The steps

The set of the steps is fixed: step 0 and five steps, one for each part of the cycle of 4.1.
Each step gives a gain alone, so the work can stop after each one. Each step starts on the word
of the owner, with a measure first (R35), and ends with the three measures of section 1.2.

### Step 0: what a copy writes — done (2026-12-10)

The measure of section 3.3. The probe, its report, the record and the study document are in
`documentation/study/copy-writes/` (commit `5ecb435`).

### Step 1: a test is a copy of the process of its worktree

**The target.** A test part runs in a copy of one parent process of its worktree. The parent
holds the compiled code. The copy has alone a median of some MB, and the session needs no
worker that loads the packages again.

**1a. A probe: a parent that holds the code.** It changes no product. It extends
`copy_writes.jl`, and it runs in a worktree of projectured-julia, in a job of `bounded-run`,
with no network.

- Three ways for the parent to get the code of a part, for the parts of step 0:
  - *ran:* the parent runs the part one time. Step 0 measured this.
  - *traced:* a copy runs the part with a trace of its compile, and the parent calls
    `precompile` for each line of the trace. No part runs in the parent.
  - *list:* the parent calls `precompile` for each line of the recorded list of the test
    package. The kernel test package has a list. The platform test package has none.
- One parent for each fast part of a suite: 86 kernel parts and 297 platform parts. The
  measures: the memory of the parent, the time of its compile on one thread, and the copies.
  An estimate of the assistant from P1 and step 0: 2 to 4 minutes of compile for the kernel
  suite, and about 38 minutes for the platform suite.
- A copy of a copy: the base, then a copy that evaluates one changed method and compiles, then
  a copy that runs a part. The measures: what each of the two has alone.

The cost on the machine, as an estimate: one core for some hours, a job of 4 GB for the kernel
and of 8 GB for the platform. The probe ends with the answer to question 1 of section 10.

**1a, the work so far (2026-12-11).** Started on the word of the owner.

- [x] The probe `copy_writes.jl` has the option `--ways` with four ways: `each_ran` and
  `each_traced` (a middle process for each part), `all_traced` and `all_list` (one parent A for
  all parts). It has `--edit Module.Path@file:line` for the copy of a copy: a process E, a copy
  of A, evaluates the definition again and compiles the calls again.
- [x] A copy traces its compile with `jl_options.trace_compile`, set at run time. The parent
  compiles each traced call as the compile ahead package does
  (`ProjecturedPrecompile.PrecompileModule._compile_recorded_call`).
- [x] A short check on 2 kernel parts passes for each way. First facts, from the same check:
  the list of the kernel test package has 5,175 calls; 4,935 resolve, the parent compiles them
  in 176 s, and it grows by 787 MB of its own. After the list, one full collection in a copy
  writes 393 MB alone. After the traced calls of the 2 parts (248 calls, 6.8 s), it writes
  125 MB alone.
- [x] K1: the kernel, 30 parts, the ways `each_ran` and `each_traced` (7 min, peak 1.7 GB). Each
  part passes in each setting (1,604 checks). With a middle process for each part:

  | the setting `collected` | ran | traced |
  |---|---|---|
  | alone: median / mean / largest | 0.9 / 20.5 / 169.3 MB | 12.1 / 30.9 / 144.8 MB |
  | time of a part: mean | 0.12 s | 0.15 s |
  | compile in the copy: mean | 0.01 s | 0.02 s |

  In the way `traced`, the median copy writes about 10 MB more, mostly in the `malloc` pages of
  the parent. The largest copies run many full collections (up to 22 in one part).
- [x] K2: the kernel, all fast parts, the ways `all_list` and `all_traced`, with the two edits of
  `ReactiveCell.jl` (lines 315 and 912), on the stock Julia (28 min, peak 4.4 GB). 89 parts;
  each passes in each of the 8 settings (5,502 checks). One parent A holds the code of all parts:

  | the setting `collected` | list | traced |
  |---|---|---|
  | calls; resolve | 5,175; 4,935 | 5,201; 5,071 |
  | compile in A | 214 s | 200 s, after 333 s of traces |
  | A has of its own | 1.77 GB | 1.24 GB |
  | a copy alone: median / mean / largest | 21.7 / 82.5 / 461 MB | 12.4 / 70.3 / 414 MB |
  | the copies: sum of the time; of the compile | 30.8 s; 4.5 s | 27.5 s; 2.5 s |
  | one quick / one full collection in a copy | 109 / 402 MB | 89 / 327 MB |

  So a large parent makes each collection in a copy expensive: the mean copy has 3.5 to 4 times
  the mean of a middle process for each part (K1). The edit of `Base.show` (line 912) makes the
  calls compile again in 17 to 19 s; the edit of `Base.getindex` (line 315), a low edit, in 102
  to 109 s. After the edit and its compile, E has 1.5 to 1.8 GB of its own.
- [x] P1: the platform, 10 parts, the ways `each_ran` and `each_traced` (23 min). Each part
  passes in each setting (392 checks). For the platform, the way `traced` is weaker than for
  the kernel:

  | the setting `collected` | ran | traced |
  |---|---|---|
  | alone: median / mean / largest | 12.8 / 42.1 / 163 MB | 44.2 / 71.0 / 211 MB |
  | compile in the copy: mean | 0.00 s | 0.10 s |

- [x] P2: the platform, all fast parts, the way `all_traced`, with `--frozen` and the two edits,
  on the probe Julia of 1b (4 h 35 min, peak 9.2 GB). 300 parts; each passes in each setting
  (20,482 checks). The traces took 2.8 h (57,824 calls), the compile in A 28 min; A then had
  4.21 GB of its own. In the same parent A, collected -> frozen: a copy alone, median 53.9 ->
  27.8 MB, mean 250 -> 133 MB; the sum over 300 copies 75.1 -> 39.9 GB; one full collection in a
  copy 1,525 -> 14 MB. After the edits, E compiled again in 0.06 s (line 912) or 24 min (line
  315); the copies of E have a median of 27.9 and 28.6 MB.
- [x] The report, the record, and the study document: `report.py`, the folders of `record/`,
  and the sections of 2026-12-11 in the study document.

**1b. A probe: the change of Julia** (section 6), on a local branch of our Julia. It measures
the parts of step 0 again with a parent that is frozen, and one quick and one full collection
in a copy. It ends with the choice of the owner: the change enters our Julia, or it does not.

**1b, the work so far (2026-12-11).** Started on the word of the owner. Section 6.5 has the
change as it is built.

- [x] `jl_gc_freeze` and `jl_gc_frozen_bytes` in `src/gc-stock.c` of the folder
  `julia-gc-freeze`, branch `gc-freeze`, on the commit of `compiler-server-1.14`: 142 lines.
- [x] The probe Julia: the runtime of the branch, and the other files of `usr` copied from
  `julia-compiler-server-1.14`, which stays as it is. The package images of the depot of the
  worktree load in it.
- [x] A stress test passes with the release runtime and with the debug runtime, so the asserts
  of the freeze hold: 309,260 checks of frozen objects that get new and old objects, frozen
  containers that grow, a task that runs after the freeze with new objects on its stack, weak
  references, `objectid`, and a second freeze.
- [x] Test files of Julia in one process that freezes before each file, against the same files
  with no freeze: `core`, `worlds`, `dict`, `arrayops`, `strings/basic`, `reflection`, `misc`,
  `channels`, `gc` and `precompile`. Both runs give 8,885,647 passes, 20 broken and the same 1
  error: `core` loads a package `Baz` that `precompile` expects to be new. The process with the
  freezes held 2,532 MB frozen at its end (peak 4.7 GB against 3.3 GB). The debug runtime with
  the release system image gives 3 failures in `misc` and `channels`, the same with and with no
  freeze: a warning that only a debug system image prints, and a new child process.
- [x] The static analysis of `gc-stock.c` passes (`clang-sa`, `clang-sagc`, `clang-safety`,
  `clang-tidy`) after `jl_gc_freeze` got `JL_CANSAFEPOINT`, as the other functions that collect.
  The change is commit `81d2aa02fb` on the local branch `gc-freeze`, not pushed.
- [x] The probe has the option `--frozen`: A freezes its heap and measures each part again, and
  each E freezes after its compile. A short check on 2 kernel parts, in the same parent A:

  | What a copy does | collected | frozen |
  |---|---|---|
  | one quick collection | 42.6 MB alone | 7.4 MB alone |
  | one full collection | 150.3 MB alone | 7.7 MB alone |
  | `test_kernel_layering` | 146.0 MB alone | 70.9 MB alone |
  | `test_inversion` | 8.6 MB alone | 8.2 MB alone |

  The freeze took 81 ms for 141 MB.
- [x] F1: the kernel, all fast parts, the ways `all_list` and `all_traced`, with `--frozen` and
  the two edits, on the probe Julia (31 min). 89 parts; each passes in each of the 10 settings
  (5,502 checks). In the same parent A of the way `traced`:

  | | collected | frozen |
  |---|---|---|
  | a copy alone: median / mean / largest | 12.7 / 69.4 / 414 MB | 10.8 / 38.6 / 287 MB |
  | the sum over the 89 copies | 6.18 GB | 3.43 GB |
  | the pool pages of the parent: mean | 39.1 MB | 4.4 MB |
  | the `malloc` pages of the parent: mean | 22.8 MB | 22.2 MB |
  | one quick / one full collection in a copy | 87 / 321 MB | 13 / 12 MB |
  | the time of the copies: sum | 26.9 s | 15.5 s |

  The freeze of 309 MB took 291 ms. The way `list` gives the same picture: the sum falls from
  7.32 to 4.02 GB. After an edit, E freezes 74 MB (line 912) or 152 MB (line 315) in 34 to 79
  ms, and its copies have a mean of 36.5 to 45.3 MB. The rest of the cost of a copy is now in the
  `malloc` pages of the parent. A copy also runs faster, because its collections do not trace
  the frozen heap.
- [x] M1, on a question of the owner: what the copies write in the heap of `malloc`. The probe
  finds the chunk of glibc that holds each changed word (`report.py --malloc`). The way
  `all_traced` of F1, with no edit (15 min). The heap of A has 1,324 MB, and 1,165 MB of it is
  free, in 39,062 chunks. Almost none of what a copy writes there is Julia data:

  | kind of chunk, frozen parent | pages of a copy: median / mean / largest |
  |---|---|
  | free: its links | 4.4 / 5.9 / 12.5 MB |
  | free: the rest (new data of the copy) | 2.3 / 16.8 / 133.3 MB |
  | in use: C and C++ data | 2.4 / 3.2 / 8.9 MB |
  | in use: big objects and arrays of the collector | 0.1 / 0.3 / 2.1 MB |

  glibc keeps the links of its lists in the free chunks, so a `malloc` or a `free` of a copy
  changes about 4 words on each of many pages of the parent. The freeze does not change these
  numbers.
- [x] M2, on the word of the owner: M1 with `malloc_trim(0)` in the frozen parent before each
  copy (`--trim`). The free memory comes from the compile: the heap of A grows from 41 to
  1,024 MB, and A gets 989 MB of its own there. The collector of Julia calls `malloc_trim(0)`
  after a full collection only when `maxrss` grew by a quarter since its last trim. In M2 that
  occurred in the freeze (A fell from 1,516 to 735 MB of its own), in M1 not (A kept 1,436 MB).
  This is the probable cause of the parents of different size in K2 and F1. The trim before
  each copy took 8 ms. The copies do not change: alone, median / mean 12.3 / 37.8 MB in M1,
  12.0 / 38.4 MB with the trim, because the links stay in the first page of each free chunk.
- [x] M3, on the word of the owner: M1 with `--hold`. Before each copy, the frozen parent trims
  its heap of `malloc`, then takes each free chunk with a `malloc` of its exact size and keeps
  it, so a copy takes its new memory on new pages. The first hold took 37,171 chunks (884 MB) in
  135 ms; the parent did not grow (842 -> 809 MB of its own). Alone, frozen -> frozen and held:
  median 11.7 -> 4.6 MB, mean 38.9 -> 22.5 MB, sum over 89 copies 3.46 -> 2.00 GB; the time of
  the copies stays (17.2 -> 17.6 s). The rest: C and C++ data in use (median 1.7 MB) and new
  objects in free cells of pool pages of the parent (mean 7.4 MB), probably pages that the
  parent got after its freeze.

**1c. The test session runs each part in a copy.** The work is in projectured-julia, in a
worktree, on a branch.

- The test runner gets a parent with one thread, which makes a copy for each part (A1, A5).
  The parent prepares as A2 says. A copy runs as A3 says, or as 1b gave it.
- The parent gets the code of a part by the way that the owner chose after 1a.
- The budget and the record count the memory that a copy has alone (A6).
- A run of each suite in copies finds the parts that can not run in a copy (A7).

**It ends with** the three measures of section 1.2, against the record of `main` with the
workers of today. The land follows "Main is green" of projectured-julia, with the approval of
the owner, and the cycle in `CLAUDE.md` and the guide of the tests get the new way.

### Step 2: the process of a worktree is a copy of the process of `main`

**The target.** One base process holds the loaded program of `main` with the code of its
tests. The parent of a new worktree is a copy of it. So a worktree starts in the time of a
`fork`, and two agents share the memory of the base. This is the smallest form of the one
system process of decision 11.

**Today.** Each worktree has a session of its own, which loads the packages from its depot.

**The first measure.** A probe with two worktrees that share one base: the memory that each
parent has alone, and the time until each is ready.

**The questions that start the step,** one at a time:

- Who starts the base process, and what is its limit of memory?
- How does a copy of the base process see the files of its worktree, and get limits of its own?
- How does the base follow `main` after a land?

### Step 3: an edit adds definitions, and the process of the worktree takes the difference

**The target.** The store holds each definition as its lowered form, with the hash of its
content as its name, and each program as a map from each slot to its definition (decisions 4,
7 and 8). An edit adds the definitions of the changed forms and one program. The process of a
worktree takes an edit as the list of the slots that differ: a copy of it evaluates those
forms and is the parent from then (decision 11, rule 3). A program that a worktree or a pin
names stays, and a definition that no such program names can leave (decision 7, rule 4). The
list of the programs of one line of commits is the history of each slot (point 1 of 2.4).

**Today.** The apply of this package finds the changed top-level forms and evaluates them, and
a trial in a copy checks what a form wrote. Of 54 real edits, 9 need a whole image. The check of
one edit of `Base.show` takes 71.1 s by an open fault of the rule of the reach.

**It stands on** the plans of the sources (2.7): when the top level only declares, an edit of
a form changes one known thing, and the trial has no case in our code. It also stands on P3:
the lowered forms of the 124 packages of projectured are stored and loaded, with six parts
that are not proven.

**The first measure.** The series "after" of the real edits
(`the-way-of-each-real-edit-is-measured.md`, its step 3), when the plans of the sources are on
`main`: how many of the edits take the way of a declared form, and in which time.

**The questions that start the step:** the name of the slot of a closure (decision 4, rule 2;
the overview names three ways); where the one store of the machine is (decision 7; the store
is one for each app folder today); who writes the store (one system process, or claims in
files).

### Step 4: a function compiles one time for the machine

**The target.** The results of inference and the machine code are in the one store of the
machine, each with what it read. After an edit, the process of the worktree infers again only
the functions that the edit reaches, and it stops at an equal result (decision 5, rule 2). Each
other result comes from the store. So the parent of step 1 fills its code from the store, and
a low edit costs what it reaches.

**Today.** A stored part saves only the work of LLVM. Each process pays the load and the
inference again. One kernel commit ended the typed code of 41,164 callers, and the whole cone
took 48 s of inference and 420 to 630 s of compile, with more than 99.9 % equal results.

**It stands on** the design in discussion `documentation/design/shared-compile.md` (decisions
S1 to S7, nothing decided) and on its probes
(`the-probes-show-whether-the-shared-compile-holds.md`, Q0 to Q6, no probe ran). The work of
this step is those probes, the decisions of the owner on S1 to S7, and then the store.

**The first measure.** Q0 (where the time of a build and of a cycle goes) and Q2 (the results
of inference in the store) of that plan.

### Step 5: a change runs only the tests that it reaches

**The target.** A run of the tests selects, with no option, the parts that the changes since a
tested commit reach.

**Today.** Before a land, the suite of each changed package runs.

**It stands on** the plan `a-change-runs-only-the-tests-that-it-reaches.md` of
projectured-julia. The owner approved that plan on 2026-12-01 ("implement the plan in
worktree"). Its steps 1 to 6 are coded on the branch `tests-from-tested-commit`, which is not
landed; its last commit is of 2026-12-01. The work of this step is that plan. When step 3
exists, the selection can read what a part read at the grain of a slot.

The step needs none of the steps 1 to 4.

## 6. The change of Julia

### 6.1 What exists

The collector of Julia 1.14 has permanent objects (`src/julia_internal.h`: the header bits
`GC_PERM` and `GC_PERM_NOT_REMSET`). An object of an image, and an object from `jl_gc_permobj`,
is permanent: the collector never frees it, and never traces it, except from the list of the
permanent objects that the program wrote into (`image_remset`). The bits come from an upstream
commit ("gc write-barrier improvements", #64913), so stock 1.14 has them.

### 6.2 The change

One new function of the runtime, with the work name `jl_gc_freeze`. A process calls it after a
full collection, when each live object is old and marked. It does three things:

1. It gives each live object of the heap the permanent bits. From then, the mark and the write
   barrier treat the object as they treat an object of an image.
2. It marks each pool page in use in the metadata of the page. The sweep skips such a page in a
   quick and in a full collection, and the free cells of the page leave the free lists. So a
   new object goes to a new page.
3. It takes the large objects and the buffers from `malloc` of these objects off the lists that
   the sweep walks.

The parent calls the function, not the copy. A write of each header in a copy makes each page a
page of the copy. In the parent, the write occurs one time, and each copy shares the result. A
copy of a frozen parent that becomes a parent itself calls the function again: only its new
objects get the bits, and they are on pages of its own.

The cost: an object that dies after the call stays until the process ends. A parent that comes
from a new start has no such garbage.

CPython has the same function for a server that makes its workers by `fork`: `gc.freeze()`.

The size is an estimate of the assistant, and no line is written: 100 to 200 lines of C in
`src/gc-stock.c`, and one exported name.

### 6.3 What it can gain

From step 0, for 30 kernel copies with the code in the parent (690 MB in the best setting of
today):

- The pool pages with equal content, at most 216 MB.
- The new objects in free cells of the parent: 233 MB of pages hold 135 to 160 MB of new
  content, so at most 73 to 98 MB.
- So the sum can fall to about 380 to 400 MB, a mean of about 13 MB for a copy in place of
  23 MB. This is an estimate of the assistant.

The larger gain is not in the mean. Without the change, one full collection in a copy costs the
whole pool heap of the parent: 76 to 88 MB with the parents of step 0, and more with a parent
that holds the code of each part. With the change, a copy can keep its automatic full
collection, a test can call `GC.gc()`, and a long part frees its own garbage.

### 6.4 The rules of the change

- The probe uses a local branch of our Julia. No product uses the change.
- The change enters the branch `compiler-server-1.14` only on the word of the owner, after the
  measure. Then `documentation/design/julia-changes.md` gets its row, with its form for
  upstream (R22), and each user of our Julia gets the new build.
- The change adds a function. A process that does not call it runs as before.

### 6.5 The change as it is built (2026-12-11)

The code differs from 6.2 in four points. The reasons are facts of the source:

1. **A frozen object gets the bits 7, not 15:** `GC_OLD_MARKED | GC_PERM_NOT_REMSET`, with no
   `GC_PERM`. `objectid` reads the word before the header of an object with `GC_PERM`
   (`src/builtins.c`), and a pool object has no such word. With the bits 7, the mark sees the
   object as marked and never traces it, and the write barrier remembers it at the first store
   of an object that is not permanent, as for an object of an image. The only other difference:
   a frozen object as a child is old, not permanent, so a store of it into another frozen object
   remembers that object one time.
2. **A task gets the bits 3 and goes to the `image_remset`.** The stack of a task changes with no
   write barrier, so the mark must trace each task at each collection. The collection after a
   full sweep traces the `image_remset`, and that trace puts the task in the remset, as for any
   task.
3. **The freeze occurs in the full sweep of a collection whose mark traced the whole heap**
   (`prev_sweep_full`). A mark after a quick sweep sees each old object as live, so a freeze
   there keeps garbage. `jl_gc_freeze` calls `jl_gc_collect(JL_GC_FULL)`; after a quick
   collection, its second collection freezes.
4. **The pages and the large objects leave the lists, and nothing marks them.** The freeze finds
   the free cells of a page from the free list of the page, gives each other cell the bits, and
   takes the page off the list of its thread or off the partial list of its size class. The large
   objects go from the young lists to a list of their own. The buffers from `malloc` stay on
   their list: their owners are marked, so the sweep keeps them.

The cost of a freeze stays as 6.2 says: an object that dies after the freeze stays. Also, the
finalizer of a frozen object never runs, a weak reference to a frozen object is never cleared,
and the free cells of a frozen page are never used again.

## 7. What the assistant proposes

Each row is a proposal of the assistant. The owner approved them with the plan on 2026-12-10.

| | Proposal | Reason |
|---|---|---|
| A1 | The first parent of step 1 is the process of a test session of today: it loads the test packages from the package files of its worktree, with Revise, and with one thread. The base process, the store and the image of the compiler server join by the later steps | it gives the gain of memory with no dependence on the open faults of the image and of the package binaries |
| A2 | The parent runs one full and two quick collections before it makes copies | step 0: the pages where only header bits change fall from 239 MB to 0.3 MB for 30 kernel copies |
| A3 | A copy turns the automatic full collection off, until the change of Julia is in our Julia | step 0: 878 MB fall to 690 MB for 30 kernel copies. The cost: a long part does not free the garbage that became old |
| A4 | The change of Julia is one function, which the parent calls after its collection. It enters our Julia only after the probe shows its gain | R35: a decision is measured by a probe; R1: the fork stays small |
| A5 | The function that makes a copy and runs a part in it is a file of the test runner of projectured-julia (`test/kernel/runner/`). This package keeps `rc_in_fork` for its trial. The two join in step 2 | no new dependency of the tests on this package for a function of about 100 lines |
| A6 | The memory budget of a run counts, for a copy, the memory that the copy has alone (`Private_Dirty` and its swap), and the memory of the parent one time. The record of a run stores that number for each part | section 4.3 |
| A7 | A part that can not run in a copy runs in a worker of today. The record names each such part and its reason | a copy has one thread |
| A8 | How the parent gets the compiled code of a part is not decided here. Probe 1a measures three ways, and the owner chooses (section 10, question 1) | compile ahead has one mechanism, and a new source of calls is a decision there |
| A9 | The order is step 1, then 2, 3 and 4. Step 5 starts when the owner approves its plan | step 1 has the largest measured gain and needs no other step. Step 2 needs the parent of step 1. Step 3 needs the plans of the sources. Step 4 needs its probes |
| A10 | The steps 3, 4 and 5 keep their details in the documents that exist: the plans of the sources, the design and the probes of the shared compile, the plan of the selection. This plan names what the cycle needs of each, and it does not copy them | one place for each design |

## 8. What is proven, and what is not

Proven by a measure:

- A fast part gives its results in a copy (P1: 383 parts; step 0: 30 and 10 parts with equal
  counts, with one exception that section 9 names).
- A copy costs nothing before it runs (0.2 MB).
- With the code in the parent, a copy of a kernel part has a median of 5 to 16 MB alone, in
  place of 205 to 225 MB, and the time of the parts falls by more than 95 %.
- Two of the writes of the collector go away with no change of Julia.
- A program from stored lowered forms loads (P3), a process takes machine code from the store
  at the first call (P4), and almost each caller of an edited function gets equal typed code
  again (P5).

Not proven:

| | Claim that needs a measure | Step |
|---|---|---|
| N1 | A parent that only compiles the code of a part, and does not run the part, gives the same gain | 1a |
| N2 | One parent can hold the code of each part of a suite: its memory, and the time of its compile on one thread | 1a |
| N3 | A copy of a copy shares both levels: the base, and the difference of the worktree | 1a, 2 |
| N4 | The change of Julia removes the equal pages and the writes into free cells, and the collector stays correct | 1b |
| N5 | The slow parts, and the parts of the other test packages, run in a copy (790 parts in all) | 1c |
| N6 | With sources that only declare, each real edit takes the way of a declared form | 3 |
| N7 | A stored result of inference gives the same program as inference, and its check costs much less than the inference that it saves | 4 |
| N8 | A low edit costs what it reaches. It needs the record of which bodies each caller copied | 4 |
| N9 | Machine code from the store works on real code, and with copies | 4 |

## 9. Risks

- **A copy has one thread.** Julia can not `fork` a process with more threads safely, and a
  copy can not add threads. A test session of today runs its workers with two threads.
- **A copy shares the open handles of the parent:** the event loop, the timers, the watches of
  files. Nothing in the copies of today gives the event loop a state of its own
  (`uv_loop_fork` of libuv is not called). Step 0 saw one sign: `test_editor_timer` throws an
  exception in each copy that compiles, and passes its 28 checks in each copy with the code in
  the parent. Step 1c must find the cause.
- **A parent with one thread compiles in series.** The estimate for the platform suite is
  about 38 minutes for one parent. Step 4 removes this cost: the parent then takes its code
  from the store.
- **A large copy.** In the first platform run of step 0, the copies of `test_pane_reader` and
  of `test_external_agent_turn` had 2.0 GB and 2.2 GB alone when they compiled.
- **The change of Julia touches the collector.** A fault there is a corrupt heap. So the change
  starts as a probe, with the tests of the collector, and a process that does not call the
  function runs as before.
- **More reuse means more harm from a record that misses a thing that it read** (R20). Sources
  that only declare lower this risk, and each answer can be checked (decision 7, rule 6).
- **Linux only.** The copy needs `fork` and `/proc/self/mem`. R32 is not served.

## 10. Questions for the owner

1. **How does the parent get the compiled code of a part?** The three ways of probe 1a: the
   parent runs the part one time; the parent compiles the calls that a copy traced; the parent
   compiles the recorded list of the test package. The assistant recommends the second way, if
   the probe shows the gain of the first: no part runs in the parent, it needs no stored list,
   and it follows an edit. It is a new source of calls, so the decision enters
   `documentation/design/compile-ahead.md` of projectured-julia before any code. The question
   waits for the numbers of the probe.
2. **Do the weights of the requirements change?** By O4 and O7, R16 (shared code memory, tier 3
   today) stands beside R4 in tier 1, and reuse stands above the disk of R12. The assistant
   did not change `documentation/requirement/requirements.md`.

## 11. Not in this plan

The side of the user of the long-term design: the bundle of the application, its change after
a land, and the update of its live data (R14); the version that a caller was accepted against,
and the age as a label; the linked document, as the binary form that prints back to source;
the split of the C heap; macOS and Windows; a part that needs more than one thread.

## 12. Where the plan stands beside the other plans

- **The long-term design** (projectured-julia) holds the decisions. This plan holds the steps
  for the side of the agent.
- **The overview** `the-compiler-server-meets-its-requirements.md` orders the work of this
  package by the tiers of the requirements. This plan orders the work by the cycle of an
  agent. Step 1 and step 2 are the long term of its sections 3.3, 3.5 and 3.10, and its item
  "the memory that processes share" (R16). Step 3 is its sections 3.3 and 3.13. Step 4 is its
  sections 3.2 and 3.7.
- **The next first goal of the overview,** "a test starts from the image of the compiler
  server", and the plan of the tests from package binaries (projectured-julia) give a parent a
  faster start. Step 1 does not wait for them (A1), and it does not replace them.
- **The plans of the sources** are the base of step 3, and the session "program database"
  does them.
