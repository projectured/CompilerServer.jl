# The compile that the processes of a machine share

> **Kind:** decision · **For:** developer · **Status:** current; an analysis in discussion, nothing decided · **Stands on:** [requirements.md](../requirement/requirements.md), `documentation/design/architecture.md`

This document analyses one shape of the compile for each process of a machine:
each worktree, agent, test and application. The owner gave the idea and the
shape on 2026-12-06 (section 1). **Nothing is decided.** The owner asked for an
analysis: "I want to further discuss this, nothing is decided yet, we just
analyse". Each decision of section 12 is a proposal until a probe measures that
it gives what its requirements want (R35).

A number "R…" is a requirement of [requirements.md](../requirement/requirements.md).
A section (§) is one of `documentation/design/architecture.md`, unless a line names another
document. "The long-term design" is section 12 of
`plan/pending/an-agent-gets-a-cheap-cycle-and-a-user-gets-a-fast-application.md`
in projectured-julia.

## 1. The idea, in the words of the owner

The owner, 2026-12-06: "we could use a single compiler server for all Julia
process which want to compile executable binaries, package binaries, function
first calls, source changes, etc. And this single compiler server could serve
all worktrees, agents, tests, etc. It could in use the parts store on the file
system and efficiently manage the shared memory of running processes to
maximise sharing."

The scenarios of the owner:

1. A process asks for an executable for a given source tree and its
   dependencies.
2. A process asks for the package binaries of a given source tree and its
   dependencies, which stock Julia can load.
3. A process asks for the machine code in memory (the parts) of a given source
   tree and its dependencies.
4. The same for the updates after a change of a source tree.

The shape, 2026-12-06: "How about this architecture: file system store for
parts, one process for in memory store for shared execution pages, one process
for compilation of a source tree reusing the shared execution pages for what's
already compiled and not changed to run top level forms, when compilation is
actually done, it's always done by the shared in memory process to avoid doing
the same work twice".

Inference, 2026-12-06: "Inference could also be shared and cached, no?" and "By
cached I also mean stored as parts".

Two shapes came before this one. Section 14 says why they were set aside.

## 2. The shape

![The processes and the store](diagrams/shared-compile-processes.svg)

| part | how many | what it does |
|---|---|---|
| the store | one for each machine | Files: the results of inference, and the machine code in packs (section 4). It outlives each process. |
| a tree process | one for each source tree that a build or a run needs | It holds the program of one version of the sources. It runs the top level of the program, lowers, infers and makes the LLVM IR of new code. It checks each result of the store that it takes, and it writes the products of its version. It is the loaded program of today (§11.4), with no LLVM of its own. |
| the code process | one for each machine and each build of Julia | It makes machine code from LLVM IR, and it is the only writer of the store. It says which tree infers a name now, so that two trees do not infer it both. It holds no program. |
| a process that runs | each test, probe and application | It maps the packs of its code read only, and it fills its own table for them (section 6). |

The memory of shared code is the page cache of Linux, not the memory of a
process: each process maps the same files, and Linux keeps one copy of each
page (section 6). So the "in memory store" of the owner is the code process
together with the page cache.

## 3. Where the compile is split

![The steps of a compile and the process of each](diagrams/shared-compile-steps.svg)

| step | what it needs | does it run code of the program? | where | what skips it |
|---|---|---|---|---|
| 1 lower | the source and the macros | yes: a macro is code of the program | the tree process | nothing yet; a third level of the store later (section 15) |
| 2 infer | the methods, the types and the globals of the version | yes: a generator, and a call that inference folds | the tree process | a stored inference result whose record holds |
| 3 the codegen of Julia | the typed code and the layouts of the types | no | the tree process | a stored inference result whose code is stored |
| 4 LLVM | only the IR | no | the code process | stored code with the hash of the IR |

The split goes after step 3, for two reasons:

- **The code process holds no version.** Steps 1 to 3 need the definitions of
  one version. Step 4 needs only the IR. So the code process needs no way to hold
  two versions of one module (R8 says why a Julia process can not), and no change
  of Julia for versions.
- **The code process runs no code of the program.** A bad edit of one tree
  (a crash, a hang, a write into a global of Base) runs only in its own tree
  process (section 8).

Step 4 alone is not most of the work: a part saves the work of LLVM, which is
a quarter of a package writer and a third of an executable build (§10). The
load and the inference are the rest. So the store keeps the results of
inference too (sections 4 and 5). How stage 6 of §3 splits between the codegen
of Julia and LLVM is not measured (probes Q0 and Q3).

## 4. The store: two levels

### 4.1 The results of inference

- **The name before inference.** The name of a result comes from what a tree
  knows before it infers: the settings, the method with its place in its
  package, the hash of its source, and the argument types. Today the name of a
  part also has the return type (`apart_part_name` in `src/apart.jl`), which
  only inference gives. In this shape the return type moves into the version.
- **A version holds the record of today** (`apart_entry`): the argument types,
  the method, the return type, the exception type, a constant result, the
  effects, the edges with their keys, the globals that the code reads by value,
  and the identity of the code. A version is the hash of its record, as today.
- **And the inferred code of a function that callers inline.** A record holds
  none today, so inference does not inline a callee that an install made, and
  the code of the caller then differs from a whole build. Package files keep the
  inferred code of such functions; a version keeps it too.
- **A group of functions that call each other is one unit.** Inference does a
  group together, and a member that is inferred alone gets another result.
  Today the full check of the records refuses about 41 parts in each image for
  this reason (§11.3).
- **The check.** A tree takes the first version of a name whose record holds in
  its own program. Only a process with the definitions of the version can check
  this, so the tree checks it.

### 4.2 The code

- **The key** is the hash of the LLVM IR, with the settings, the build of Julia
  and the processor target. The key is exact: the same IR gives the same code.
- **A result of inference names its code.** So a hit at 4.1 skips the steps 2,
  3 and 4. The key of the IR finds the code of two results that give the same
  IR, and of two trees that ask at the same time.
- **Packs.** The code process appends the code of new parts to a pack, a file
  that it never changes before its end. A part never moves. Linux allows about
  65,000 mappings for a process by default, and projectured has 127,000 parts
  (§11.3), so a process maps packs, not parts. The grain of a pack is open
  (section 15).
- **Writes.** A result of inference is written whole by a rename, as today
  (`src/store.jl`). A process maps a pack only up to the length that the store
  names as complete.

## 5. Inference that the trees share

![The lookup of one function](diagrams/shared-compile-lookup.svg)

- **A missing result is computed by the first tree that needs it**, not by the
  code process. Inference and the check of a record both need the definitions
  of the version, so they run where the version is.
- **Each other tree reuses it**, after it checks the record against its own
  program. The check is a lookup for each edge, as the load of a package file
  does, and it costs much less than inference.
- **Two trees do not infer one name at the same time.** Before a tree infers a
  name, it tells the code process. A tree that needs the same name waits for
  that result and then checks it.
- **What runs more than once:** the check in each tree, and the inference of a
  name whose stored record does not hold in a tree.
- **Correctness** stands on what the package files of Julia stand on: the edges
  name each thing that a result depends on. The known gaps are those that the
  design of today handles: generated functions (the trial runs each generator
  again, §11.3), inference at run time (the `U` entry of the record of a
  result, §11.3), and groups (4.1). R20 holds when the check is complete. R17
  and R18 also need the rule of groups.

## 6. Code pages that the processes share

![A pack that three processes map](diagrams/shared-compile-pages.svg)

- **A pack is like a shared library.** Its code pages are mapped read only by
  each process, and each process has a table of its own beside each pack: the
  slots (types, constants, globals) and the callees. The code reads a slot and
  calls a callee through the table. So the load of a process writes no code
  page, and each code page stays shared.
- **An unchanged caller calls the callee of its own version.** When an edit of
  tree B changes a callee and keeps the caller, both trees map one code of the
  caller; the table of tree B names the new callee.
- **The page cache holds the shared pages.** The code process needs not keep
  them in its own memory. When the code process crashes, each process keeps the
  code that it mapped. A pack that the cleanup deletes stays for each process
  that maps it.
- **Code with no key can not go into a pack.** 17 of the 32,198 functions of the
  executable of the test project have a part that can serve no build: a literal
  object with no key, a type of a module with no path, a method that Base
  deleted (`documentation/design/julia-changes.md`). Such code stays in the process that made
  it.
- **The tables of unwind and of the debugger** of a pack are registered in each
  process (change 27 of `documentation/design/julia-changes.md` for unwind).

## 7. The scenarios

| scenario | how |
|---|---|
| 1 an executable | The tree process of the version takes the parts, and a writer of today writes the image from them (§11.3). LLVM runs in the code process. |
| 2 package files that stock Julia loads | The writers of today take the parts. The open points of the first analysis stay: the build ids of the cascade, the absolute paths of the sources, the output mode for a whole process. |
| 3 the code in memory | A process maps the packs of its code. A first call that needs new code asks the tree process of its version, which looks up the store first (section 5). |
| 4 the updates | The tree process applies the edit, with the trial in a fork (§11.4). It infers only the functions whose record does not hold, gets their code, and gives the difference to each process that follows its tree (R14). |

A process with no compiler (R10) can not infer at its first call. It asks the
tree process of its version, which starts from the image of the version when
none runs (section 15).

### 7.1 A use case, step by step

An agent works in worktree B, made from `main`. Tree process A holds `main`
already. The agent edits one function `f`, runs a test, and asks for an
executable. The words in brackets say where the data goes: **disk read**,
**disk write**, **shared** (pages that each process maps), **private** (the
memory of one process), and **message** (between two processes). Section 16
asks whether the code process earns its place.

![One use case, step by step](diagrams/shared-compile-sequence.svg)

**The machine starts.**

1. The first process that needs the code process starts it. It reads the index
   of the store (**disk read**), holds no program, and waits for messages.

**Tree process B starts.**

2. B starts Julia and loads the packages of worktree B: it reads the sources
   and runs their top level (**private**: the methods, the types, the
   constants).
3. **The lookup**, each time B needs the code of a function, to run a top-level
   form or anything later:
   1. B makes the name of the function from the method, the hash of its source
      and the argument types, with no inference.
   2. B reads the versions of the name in the store (**disk read**). When the
      record of a version holds in its program, B makes the code instance from
      the record, with no inference.
   3. When the code of that version is in a pack, B maps the pack read only. Its
      pages are in memory already when A uses them (**shared**). B fills its own
      table (**private**), and the code runs.
   4. On a miss, B asks the code process whether another tree infers the name
      now (**message**). When one does, B waits and looks again. When none
      does, B infers the function. Inference needs the callees, and each callee
      goes through this same lookup: the lookup recurses.
   5. B makes the LLVM IR, and sends it to the code process with the result of
      inference (**message**).
   6. The code process hashes the IR. When the code exists, it answers where it
      is. When not, it runs LLVM, appends the code to a pack, writes the result
      of inference (**disk write**), and answers "pack P, offset X"
      (**message**).
   7. B maps the pack and fills its table, as in 3.3.

   B is at the commit that A built, so almost each lookup is a hit: no
   inference and no LLVM. B pays for the load of its program and for the checks
   of the records.

**The agent edits `f`.**

4. B sees the changed file and finds the changed top-level forms. The trial
   runs the edit in a fork of B (**shared**: the fork copies a page only when it
   writes it). An edit that the trial refuses takes a slower way (R21).
5. B applies the edit. Julia ends the code that depended on the old `f`, and
   each function that needs code again goes through the lookup:
   - the new `f` is a miss, because its source changed: B infers it, the code
     process compiles it, and one new part goes to the disk;
   - a caller that only calls `f` keeps its code, because its record still
     holds; the table of B now points it to the new `f`;
   - a caller that inlined `f` is a miss: inference and LLVM again.
6. A sees nothing of this. Its table keeps the old `f`, and A and B still share
   each unchanged code page.

**The agent runs a test.**

7. A fork of B runs the test, and shares all the memory of B; or a new process
   of version B starts, and runs the same lookup. Each maps the same packs as A
   and B, so a function that was compiled once has one copy in the memory of
   the machine.

**The agent asks for an executable.**

8. B writes the image from the parts of the store (**disk write**). It compiles
   nothing that the store holds.

**Later.**

9. The edit lands on `main`, and A applies it. Each lookup of A is a hit on
   what B made: no inference and no LLVM.
10. Worktree B goes. Its process ends, and its private memory with it. The
    store keeps the parts, and the cleanup removes a part that no product took
    for a grace time.

**When something fails.** A crash of B stops only B. A crash of the code
process stops no process that runs: each keeps the code that it mapped, and the
trees wait for a new code process. A reader takes no file of the store half
written: a result is written whole by a rename, and a reader maps a pack only
up to the length that a result names.

| where | what |
|---|---|
| disk | the sources, the store (the results of inference and the packs), the images |
| shared memory | the code pages of the packs and of the images: one copy for the machine |
| private memory | the objects of the program of each process, its tables, its heap |
| messages | between a tree and the code process: "who infers X?", "the IR and the result", "the code is at pack P, offset X" |

## 8. Faults

- **Code of the program runs only in the tree process of its tree.** A bad edit
  stops at most that tree. The trial in a fork refuses the edit first, when it
  can (§11.4).
- **The code process runs LLVM on IR.** LLVM can crash or hang on some IR. The
  code process then sets that IR aside, answers the error to the tree, and
  starts again; the build of that tree takes the next way (R21).
- **A crash of the code process** stops no process that runs: each keeps the
  code that it mapped. The tree processes wait for a new code process. The
  store on disk stays whole (R28).
- **Trust.** One user on one machine. The code process checks each IR with the
  verifier of LLVM before it compiles it.

## 9. Threads

A tree process keeps one Julia thread, so the trial by a fork stays safe
(§11.4). The cores of the machine go to LLVM in the code process, so the build
keeps its threads (D4 of the plan of the switch). Inference in a tree process
runs on one thread, as in the loaded program of today.

## 10. Changes of Julia

1. The entry `jl_emit_objects` (change 1) splits in two: one makes the LLVM IR
   of the parts, in the tree process; one makes objects from the IR, in the code
   process.
2. Code reads its slots and calls its callees through the table beside its pack,
   and an install maps a pack in place of a copy. Today `jl_install_objects`
   (change 3) copies each part into the memory of the process.

The question at the first call needs no change of Julia: `jl_set_typeinf_func`
sets the function that the runtime calls when a method instance has no code
(P4 of the long-term design, its section 12.21;
`documentation/study/probe/first_call.jl`).

No change for two versions of one module in one process. A code instance from a
stored result is made by the package, as `install_apart` does today; whether it
needs a change of Julia for the inferred code of 4.1 is open.

## 11. The requirements

| better | why |
|---|---|
| R9, R34 | Inference runs once for each machine, and LLVM once for each IR. Today a part saves only the work of LLVM; the load and the inference are paid again (§10). |
| R8 | One store for each machine. Today the one command keeps a store for each app folder. |
| R16 | Each process of the machine maps the same code pages. |
| R28 | Code of the program runs only in its own tree process. |
| R5 | LLVM runs on each core in the code process, and the fork of the trial stays safe. |
| R3 | An edit in tree B finds the inference and the code that tree A made. |
| R10, R15 | A first call takes code from the store. |
| R25, R29 | One writer of the store. |

| harder | why |
|---|---|
| R4 | Each tree process holds a heap of its own, as today. The heaps share pages only when each tree process starts from one image (JuliaLang/julia #64840). |
| R27 | A call through a table can be slower than a direct call. |
| R26 | A first call that needs new code waits for the code process. |
| R12 | The inferred code of 4.1 costs disk. |
| R1, R22 | The changes of section 10. |
| R20 | A result serves another tree only when its edges name each thing that it depends on (the row "R7, R8, R9, R24 against R20" of the requirements). |
| R17, R18 | The rule of groups (4.1). |
| R32 | Mapped packs and the fork: Linux first. |

## 12. The decisions and their measures

R35: each decision names the requirements that it serves, and a probe measures
that it gives what they want. No decision here has a measure yet.

| decision | serves | costs | the measure | probe | result |
|---|---|---|---|---|---|
| S1 one store for each machine, with one writer | R8, R9, R25, R29 | R12 | the functions that tree B compiles after tree A built the same commit; the processor time of 4 trees with the same edit | Q1 | not measured |
| S2 results of inference in the store, under the name before inference | R9, R34, R3 | R12, R20 | the time of inference that a tree saves, against the time of its checks; the bytes of the store; the digest of the program against a fresh load | Q2a, Q2b | not measured |
| S3 the split after the codegen of Julia | R5, R28, R9 | R26 | how stage 6 splits between the codegen of Julia and LLVM; the time of a round trip of IR; the bytes of the IR | Q0, Q3 | not measured |
| S4 packs that processes map, with a table for each process | R16, R4 | R27, R26 | the proportional size (`Pss`) of the code of 4 processes, against private copies; the time of a workload with calls through the table, against stock; the time to map and fill at the start | Q4a, Q4b, Q4c | not measured |
| S5 code of the program only in tree processes, each with one Julia thread | R28, R5 | R3 | what tree A and an application see when tree B crashes, hangs or takes all memory; the wall time of a build against today | Q0, Q5 | not measured |
| S6 a group that calls itself is one unit | R20, R17 | R12 | the parts that the check refuses for groups: about 41 in each image today (§11.3) | Q2b | not measured |
| S7 who coordinates the trees: a code process, or claims in files (section 16) | R9, R34, R3, R5, R28 | R1 for a code process; work done twice for claims | the work that two trees do twice; the time of the waits; the wall time of the tree of a person while 8 trees build; a kill of a holder of claims, and of the code process | Q1, Q3, Q6 | not measured |

The probes, their cases and their order are in the plan
`plan/pending/the-probes-show-whether-the-shared-compile-holds.md`. The long-term
design measured some parts of this shape already; that plan lists them (its
section 1.1).

## 13. Against the long-term design

| decision of the long-term design | this shape |
|---|---|
| 4: a version maps each slot to its definition | The table beside each pack is the slots of a version, in machine code. |
| 5: one compiler serves each process, which asks at its first call | LLVM: the code process serves each process. Inference: the tree process of the version, with results that each tree shares. |
| 6: a process has one program for its life, and follows a change only when it asks | The same for a process that runs. A tree process follows its tree. |
| 7: one store for each machine; a value is mapped, not copied | The same. |
| 8, rule 4: lowered forms and bundles in the background | A third level of the store, later (section 15). |
| 11: one system process, the only writer of the store; a loaded program for each worktree | The same: the code process, and the tree processes. |

## 14. Shapes set aside

- **A coordinator with a loaded program for each version.** The first analysis
  (2026-12-06). The owner: "I don't really like the coordinator, I would really
  want to have a single compiler server which would share its compiled
  functions with other processes."
- **One process with each version.** The second analysis (2026-12-06): one
  process holds each version, with a level of indirection for modules (the
  owner: "different versions of the same module can live in the same compiler
  server. We can modify Julia for this"). Three forms were analysed: a world for
  each version, a copy of each changed module and of each module above it, and
  a context of a version for each name (decision 4 of the long-term design).
  Each runs the code of each tree in the one process: a macro, a generator, a
  call that inference folds, and the top level of each edit (R28). Nothing
  frees an old world (R4); the process needs many threads and the trial needs
  a fork with one (R5); and the image writer writes the whole heap, so a
  product of one version needs a writer of its own. The owner then gave the
  shape of this document.

## 15. Open points

1. The grain of a pack, and the cleanup of a pack that holds parts that no
   product names (R25 against R12).
2. Who writes a result of inference: the code process only (decision 11 of the
   long-term design), or each tree by a rename.
3. The code that a process makes itself: an `eval`, a method that a test
   defines, a session at a prompt. The JIT of the process, as today, or the
   code process.
4. The first call of a process with no compiler (R10): a tree process of its
   version, started from its image when none runs.
5. Lowered forms as a third level of the store (decision 8, rule 4).
6. More than one build of Julia on a machine: a code process for each build,
   and the build in each key.
7. Where this design goes when it is decided: the overview plan
   (`plan/pending/the-compiler-server-meets-its-requirements.md`, sections 3.2
   and 3.7), and the long-term design in projectured-julia.
8. Whether the code process earns its place, or claims in files coordinate the
   trees: the probes Q3 and Q6 measure both forms, and the measures choose
   (section 16).

## 16. Does the code process earn its place?

The owner, 2026-12-06: "One question is, does the code process really earns
it's place? What follows is just an idea. It could be replaced by a mechanism
which writes a placeholder file into the store when it starts producing machine
code. This would allow for synchronisation. As for sharing loaded code, there
could be an agreement among the running processes how to find the shared packs,
so they would find each others shares without a coordinator. I'm not sure this
would work and it would be beneficial, so think about it and push back if
necessary."

The analysis of the assistant. Each job of the code process, and what does it
with no such process:

| job of the code process | with no code process | the price |
|---|---|---|
| it shares the code pages | Nothing replaces it, because it never did this: the page cache shares the pages, since each process maps the same files of the store. The layout of the store (a name, its versions, the pack and the offset of a code) is the agreement by which the processes find the code of each other. | none |
| it says which tree infers a name now | A claim file for the name, held with a lock of the kernel (`flock`). A tree that finds the lock held waits on it. The kernel drops the lock when its process ends, also by a crash. | A plain placeholder file stays after a crash, and needs a timeout or a check of its process. The lock needs neither. |
| it runs LLVM for each tree | Each tree runs LLVM itself, on threads of LLVM, as the loaded program does today (`jl_emit_objects` with its threads, `src/apart.jl`). No IR goes between processes, and `jl_emit_objects` does not split (section 10). | The fork of the trial must not happen while threads of LLVM run. |
| it finds equal IR | The key of the IR stays in the store, and a tree looks it up before LLVM. | Two trees that make the same IR at the same moment both compile it. |
| it is the only writer of the store | A result is written whole by a rename, as the writers of package files do today. A pack has one writer: the process that made it appends to it, and each other process maps it up to the length that a result names. | More and smaller packs: more mappings in a process, and more pages that are partly filled. A compaction under a lock of the whole store joins them later. |
| it shares the cores of the machine | A job server: a count of tokens that each thread of LLVM takes, as the job server of GNU make does, over a file or a pipe of the store. | It caps the threads of the machine, and it gives no order: the edit of a person does not go before a build in the background. |

Three more facts:

- **A wait inside inference can deadlock**, with or without a code process.
  Tree B holds the claim of X and needs Y; tree A holds the claim of Y and needs
  X. So X calls Y and Y calls X: a deadlock needs a cycle of calls that spans
  the claims of two trees. A code process sees each claim and each wait, so it
  finds such a cycle exactly. Files do not show it, so a tree that holds a claim
  waits for another one only up to a time limit, and then does the work itself.
  The first rule of the analysis, that a tree that holds a claim never waits,
  does work twice too often: when two trees start from different functions that
  call one function g, the second tree infers g and each callee of g that the
  first tree holds, so it does a whole part of the call graph again, not one
  small unit. With the time limit, work is done twice only for a cycle or for a
  tree that holds a claim longer than the limit.
- **Many writers follow one format.** Two worktrees can hold two versions of
  CompilerServer.jl itself. With one writer, one version writes the store; with
  many, each does. The format number of the store (`APART_STORE_FORMAT`) must
  then keep apart each version that writes another format.
- **Decision 11 of the long-term design changes**: one system process, the only
  writer of the store, becomes a store with many writers and no such process.

So two forms of the design stand side by side:

| | the form with a code process | the form with claims |
|---|---|---|
| who says which tree infers a name | the code process | a claim file with a lock of the kernel |
| a cycle of waits | found exactly by the code process | broken by a time limit |
| LLVM | in the code process, one queue for the machine | in each tree, with a job server for the cores |
| the writer of the store | the code process | each tree; a pack has one writer |
| decision 11 of the long-term design | holds | changes |

**The owner decided how to choose** (2026-12-06): "We should probe the current
and this new design against the requirements and choose based on that.
Decision 11 may be overturned if necessary. Performance measures drive the
design." On the claims: "I'm a bit afraid of the lock held no lock is waited for
design may result in a lot of duplicated work, but maybe not if the unit of
work is small enough." That fear holds for the first rule, so the form with
claims waits with a time limit (above).

The assistant proposed the form with claims: it has no process that lives long
and can stop each tree at once (R28), no round trip of the IR (R26), and no
split of `jl_emit_objects` (R1); and it loses an order of the work across the
trees (R3 for the person who waits, R5). The probes Q3 and Q6 of the plan
`plan/pending/the-probes-show-whether-the-shared-compile-holds.md` measure both
forms, and the measures choose (decision S7 of section 12).

### 16.1 The unit of a claim

The owner, 2026-12-06: "Can a build cheaply identify what it needs to infer
together at once and lock that? I'm thinking about if a different locking
scheme could help."

What a tree knows before it infers:

- **After an edit, most of it.** The apply ends the code that depended on the
  old definitions, and Julia keeps the list of the callers of each code, so the
  set is known at the apply, before any inference (`bench/reach.jl` reads it
  that way). What the new code calls for the first time is known only when
  inference finds it.
- **The groups of functions that call each other**, from the stored results of
  an earlier version: the edges of each result form a graph, and its strongly
  connected parts are the groups, found in one pass over the graph. A result can
  name its group when it is written, so a lookup gives the group with the name.
  A new function is a group of its own until inference finds more.
- **At the first build of a tree, little.** Its lookups are mostly hits; the
  manifest of an earlier build of a nearby version tells what the build will
  need.

The units of a claim:

| unit | known before inference | a cycle of waits | work done twice | waits |
|---|---|---|---|---|
| one name | yes | possible inside a group whose members two trees enter from different ends; the time limit breaks it | the part of a cycle, and each wait that the time limit ends | short |
| one group of functions that call each other | yes, from the edges of earlier results | only when the calls of two versions differ so that they make a cycle together: rare; the time limit stays for that case | rare | short |
| the whole set of an edit | after an edit, all but the new calls | none between trees that hold the same set | none when the trees apply the same edit; the overlap of two different sets | a tree waits for the whole set of the other |
| the names of a set, each locked in one order of the names | as the set | none: the order rules a cycle out | the names that inference finds later | a tree waits on the overlap until the other tree ends its set |

A cycle of waits needs a cycle of calls across the claims of two trees, and in
one version a cycle of calls is a group. So with the group as the unit, a tree
can wait without a limit in nearly each case, and almost no work is done
twice. The group is also the unit that the store keeps (4.1, decision S6), and
the unit that inference does together. The whole set of an edit is a fast way
for trees that apply the same edit, as the trees of agents after a land do: one
claim in place of one for each group.

The proposal of the assistant: the group as the unit, with the time limit only
for a cycle across two versions, and the set of an edit as a fast way. The probe
Q6 measures the name, the group and the set.
