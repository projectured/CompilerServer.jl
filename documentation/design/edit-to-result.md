# From a saved edit to a test result, with the tree of holders

> **Kind:** design · **For:** developer · **Status:** a map in discussion, nothing is built from it · **Stands on:** [information-flow.md](information-flow.md), [tour-server.md](tour-server.md)

The document [information-flow.md](information-flow.md) says what is computed from what, and it
names no process. This document puts each of those steps in a place: a process, its memory, or a
disk. It does this for one use, the daily work on projectured-julia: a person or an agent saves an
edit in a worktree and wants the result of the tests that the edit can change.

It answers three questions:

1. Which process does each step, where does its result stay, and for how long?
2. What does the measured probe do today, and what does real work need?
3. Which decisions are open?

## 1. The answer

- **The shape of the probe is right for the goals.** The large thing, the loaded program, is in
  shared memory one time. The slow thing, the compile, is in a process that ends, and its result
  is on a disk. Nothing in real work that this document found asks for another shape.
- **The probe takes almost no real commit.** It reads only the files of the kernel, and it
  evaluates new text but deletes nothing. In one month, 1 of 363 commits changes only functions of
  the kernel. Section 4 has the count.
- **The larger part of what is missing exists in `src/`.** The apply and the file of changes of
  CompilerServer.jl take a changed type, a constant, an `export`, a `using`, a macro and a deleted
  function. The probe uses only the file, and not the apply.
- **Three parts exist nowhere:** the life of a worktree over many edits, the code of a new test,
  and a check of the results against a normal run.

## 2. The goals that decide

| Goal | The measure |
| --- | --- |
| a short cycle | the time from the saved edit to the last result |
| memory is limited, and a disk is cheap | the sum of Pss of all worktrees, and its peak. Pss counts a page that n processes share as one n-th for each. |
| little machine time | the processor time after an edit |
| a correct result | the result is that of a new process that loads the same files |

## 3. The flow

### 3.1 One edit that was measured

The worktree W1 of the probe stands at a commit of projectured-julia. An edit changes the bodies
of 3 functions. The sample has 10 test parts of the platform suite.

| Time after the edit | What happens |
| --- | --- |
| 0.0 s | The files of the worktree have the edit. |
| 0.0 to 2.4 s | The compiler child finds the 3 functions. Julia ends 3,502 pieces of compiled code that depend on them. The child finds that most of them stay correct, compiles the others, and writes one file. |
| 2.4 to 2.6 s | The holder of W1 loads the file. It then has 70 MB that it does not share. |
| 2.6 to 5.1 s | 6 of the 10 parts use code that changed. They run at the same time, each in its own fork of the holder. The other 4 keep their results. |

The times are those of one run (`record/workload/workload-b` of the study
[holder-tree](../study/one-server/holder-tree/README.md)). Two other worktrees got their edits at
the same moment.

### 3.2 The places

![The steps of an edit, and the place of each](diagrams/edit-to-result.svg)

A **holder** is a process that only loads files and makes forks. A **use list** is the list of the
calls that a test part made in its last run.

| Step | Who does it | Where the result stays | How long |
| --- | --- | --- | --- |
| 1. Find the definitions that differ between the files and the holder | the compiler child | its own memory | until the child ends |
| 2. Apply them: evaluate, delete, evaluate again what depends on them | the compiler child | its own memory | until the child ends |
| 3. Keep the compiled code that stays correct | the compiler child | its own memory, and a list in the file of changes | as the file |
| 4. Compile the calls of the use lists that have no valid code | the compiler child, on all cores | the file of changes, on disk | until no worktree and no commit needs it |
| 5. List the test parts whose calls changed | the compiler child | disk | until the next edit |
| 6. Load the file | the holder of the worktree | memory of the holder, which its forks share | section 5.2 |
| 7. Run each listed part | one fork of the holder for each part | the result and the new use list, on disk | until the next run of the part |

### 3.3 What each place is for

- **Shared memory** holds what many processes read: the program. One root holder has it, and each
  other holder adds only its difference.
- **Memory of its own** holds what is large and needed for a short time: the work of the compiler,
  0.9 to 2.1 GB in the sample, and the data of a test.
- **A disk** holds what must stay when a process ends or the machine starts again. With a full
  store, the three worktrees of the sample are ready in 11.3 s. With an empty store they need
  57.2 s.

## 4. What real edits need

This count reads the 917 commits of projectured-julia on `main` from 2026-11-15 to 2026-12-15 that are no
merges. 363 of them change code outside a comment or a docstring. A commit collects many saved
edits, so a single edit asks for less than this table says.

**Where the code changes.** Each commit counts one time, at its lowest package:

| The lowest package that the commit changes | Commits |
| --- | --- |
| kernel | 52 (14 %) |
| platform | 147 (40 %) |
| a domain, an adapter or a backend | 64 (18 %) |
| an entry file of a package | 25 (7 %) |
| only tests | 75 (21 %) |

320 of the 363 commits (88 %) change a test file, and 101 (28 %) add a function to one.

**What changes.** Each row adds one kind of change to the rows above it:

| The tree can take | Commits that it then takes completely |
| --- | --- |
| a changed or a new function | 116 (32 %) |
| + a function that is deleted | 123 (34 %) |
| + a new type, constant, file or module | 129 (36 %) |
| + a changed `using`, `export` or `include` | 189 (52 %) |
| + a changed or deleted constant | 244 (67 %) |
| + a changed or deleted type | 301 (83 %) |
| + a macro, another top-level form, a deleted file, a `Project.toml` | 363 (100 %) |

So the premise P2 of the map of the information flow, "most changes are changes of a function",
holds for the count of definitions: 5,966 of 7,155 changed definitions are functions, when each
`using`, `export` and `include` is left out. It does not
hold for the count of commits. A tree that takes only functions sends two of three commits to
the slow way.

## 5. What exists and what is missing

### 5.1 The steps

| Step | The probe | `src/` of CompilerServer.jl | Missing for daily work |
| --- | --- | --- | --- |
| 1. Find the difference | the files of the kernel | all files of the packages of a project | the test packages as a part of the project |
| 2. Apply | evaluates new text; deletes nothing; no edit with a changed type was tried | takes functions, types, constants, `using`, `export`, `include` and macros. A file does not take a plain global variable, a new module or a top-level statement that gives another result. | the child of the tree must use this apply. The apply needs the place of the expression that defined each method, and a method from a package file has none. Section 5.4 has the edits that stay. |
| 3. Keep correct code | yes, with rules; the full proof is open | no | a check of the results, section 5.3 |
| 4. Compile | the calls of 10 parts | the code of an executable | the calls of all parts. The stored lists of all test packages have 69,877 different calls; the sample has 11,391. |
| 5. List the parts | yes, from the calls only | no | a part that reads a data file must say so |
| 6. Load | the first edit of a worktree | one file with all edits, at the start of a program | the second edit and each later one, section 5.2 |
| 7. Run | 10 parts | no | the whole suites; a fork must see the files of its own worktree, because each worktree runs at one neutral path; the packages that open a window or a database in a process that forks |

A new or a changed test has no use list. Its first run compiles in the fork, and that code ends
with the fork. So its second run compiles the same code again, when the first run does not write
its use list. The list must come from each run.

### 5.2 The life

The probe makes one edit in each worktree. Real work makes many, and `main` moves too: it moved
45 times with code in the last 14 days.

| Event | What must happen | Known |
| --- | --- | --- |
| a worktree starts | fork the holder of its commit | 10 to 11 s for the first worktrees of the sample with a full store |
| the second edit | see the table below | not measured |
| `main` moves | a compiler child writes the file from the old commit to the new one; a new commit holder loads it | measured for two commits |
| a worktree ends | its holder ends; its files go | not built |
| the machine starts again | each holder loads its files from the disk | measured with three worktrees |
| a `Project.toml` or the Julia changes | a new root | 57.2 s for the sample, with the packages compiled |
| the memory is short | the holder that waited the longest ends; its file stays | not built |

**The second edit has three ways:**

| Way | Time of an edit | Memory |
| --- | --- | --- |
| **a.** The holder loads each new file on top of the last one. | depends on this edit only | grows with each edit: 70 MB for the edit of section 3.1, 231 MB for a change of 5 low functions |
| **b.** Each edit makes a new holder from the commit holder. Its file holds all edits of the branch. | grows with the branch. In the build of a large application, which has such a file, an edit took 57.3 to 96.4 s late in a series of 54 edits, and 14.9 s at best. | does not grow |
| **c.** Way a for each edit. When the holder passes a limit of memory, way b one time, while nobody waits. | depends on this edit only | has a limit |

The proposal of this document is way c. Its two halves are built from the same steps.

### 5.3 The correct result

Step 3 keeps code that stock Julia would compile again. Rules close each way to a wrong result
that the study found, but the proof that no other way exists is open.

**The owner decided on 2026-12-15 that the run before a land uses the tree too:** "I want to make
the test before a land be faster, the CI on GitHub runs the normal test run anyway". So the two
runs on this machine, in the edit loop and before a land, use the tree. The normal run is the one
of the CI, after the push.

**What a land run costs today.** A run of the whole platform suite takes 11.1 minutes (the median
of 4 runs in jobs of 8 cores). Its 306 parts take 2,243 s together. 2,070 s of them (92 %) are
compile, and 174 s are the work of the tests. The longest part works 36 s. So the limit for this
run is under a minute, plus the compile of the change. No run of a whole suite in the tree exists,
so this is a limit and not a measure.

**What the decision asks of the tree:**

- **Whole suites.** A land needs each part of the suite of each package that the branch changed.
- **A fault of the tree can reach `main`.** The CI finds it later: in the last 14 days, the median
  from a push to the first run that passed was 2 h 46. A branch that starts from `main` in that
  time has the fault too.
- **A part that fails in the CI and passed in the tree at the same commit** is a fault of the tree,
  or a difference between the two machines. Each such part needs an explanation, because it is the
  only check of step 3 in daily work.

The proposal of this document for the parts to run: the edit loop runs the parts that the edit
reaches, and a land runs each part of the suite. With the compile gone, the other parts cost
little. A land then does not depend on the list of step 5, and a part that reads source files,
such as a layering guard, always runs.

### 5.4 An edit that the tree can not take

`src/` finds each edit that a file can not take, and it gives the reason. Then the worktree needs a new process that
loads its files. For a change in a low package, this takes about 2.5 minutes today. The result is then as slow as today, and never
wrong. In a series of 54 real commits of a large application, 41 changed its program. A file of
changes took 32 of them. The other 9 had two causes, a loop at the top level and one macro.

## 6. The measures, today and in the probe

The sample is the 10 platform parts in three worktrees that get their edits at the same time.
Today means one open test session for each worktree, which applies the edits with Revise.

| Measure | Today | The probe |
| --- | --- | --- |
| the edit to the last result: 1, 3 and 5 changed functions | 56.4, 26.1, 113.9 s | 2.4, 5.1, 11.3 s |
| the three worktrees are ready | 284.6 s | 11.3 s; 57.2 s with an empty store |
| the peak of the sum of Pss after the edit | 12,033 MB | 2,732 to 3,215 MB |

Two limits of this table:

- **The numbers of today are from before a change of one test.** That change removed 3.2 to 3.7 s
  of waits in the tree. Today gains from it too, and nobody measured how much.
- **The sample holds an expensive part.** One part compiles for 37 s after the smallest edit. A
  request for one cheap part to an open session takes 3 to 5 s today, so there the tree wins
  little time. It wins memory in each case.

## 7. The decisions

Each proposal is one of this document, and not a decision, when the row does not say so. The plan
`plan/pending/the-tree-of-holders-runs-the-tests-of-the-kernel-and-the-platform.md` takes them up.

| | Question | Proposal |
| --- | --- | --- |
| Q1 | For what can a result of the tree be used? | **decided by the owner, 2026-12-15:** for the edit loop and for a land; the CI is the normal run (section 5.3) |
| Q2 | What does the first usable tree take? | **decided by the owner, 2026-12-15:** the suites of the kernel and the platform, with each kind of change that the apply of `src/` takes. 181 of the 363 commits (50 %) change only these two packages and their tests. The suites of the domains and a second application follow in later plans; the packages that open a window or a database come last. |
| Q3 | What does a root hold? | in the first version the kernel, the platform and their test packages, one root for each set of dependencies. The domains, and a second application that stands on projectured-julia, are later holders below that root. |
| Q4 | How does a holder take many edits? | way c of section 5.2 |
| Q5 | When does the work start? | when somebody asks for a result, not at each save of a file |
