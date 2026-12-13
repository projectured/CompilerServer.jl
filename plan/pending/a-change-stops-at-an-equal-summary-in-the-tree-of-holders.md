# A change stops at an equal summary in the tree of holders

> **Status (2026-12-13): proposed, and no step is started.** The owner said "yes" to the question
> "Do I write that plan, for the stop of a change in the tree of holders with a measure on the
> platform sample, into the plan folder of CompilerServer.jl?". The decisions of section 3 are
> proposals of the assistant.

## 1. The frame

- **The goal** is the goal of the session: a more efficient use of the resources and a shorter
  development cycle. The three measures are the time from an edit to the result of a test part,
  the memory that one more agent costs, and the machine time of the tests and of the waits. The
  tree must beat the stock way in each measure.
- **The problem.** A change of the body of a method ends the code of each caller, and of each
  caller of a caller. Julia compares no result type and no effect. So the compiler child of a
  worktree compiles the whole cone again. For the large change of the platform sample that is
  49,755 code instances, and the child needs 28.4 s of the 34.6 to 35.1 s from the edit to the
  last result.
- **What is known.** The study `documentation/study/one-server/equal-summary/README.md` has the
  rule, and two probes:
  - With a safe rule over the data that Julia stores, 0.6 % to about 20 % of the method instances
    of the cone need new code. For the large change that is about 9,700 of 49,676.
  - A jump of 14 bytes at the entry of old machine code sends each kept caller to the new code.
    It costs one private page of 4 kB.
- **This plan puts the parts together** in the compiler child and in the holder of the study,
  and measures the time and the memory on the platform sample.
- **The base** is the result of `plan/done/the-tree-of-holders-needs-less-time-and-memory.md`
  with its five improvements. Section 5 has its numbers and the numbers of the stock way.
- **No change of Julia and no change of a product.** The code is in
  `documentation/study/one-server/holder-tree/`, on the branch `one-server`. The Julia is that of
  the branch `fork-threads`. The folders of the sample are those of `/var/tmp/h8`.
- **The list of the steps is fixed.** A new step needs the word of the owner.
- **The owner judges the result.** This plan promises no number.

## 2. The words

- The **summary** of a code instance: its result type, the type of its exception, its constant
  result, its effects, and the escape facts of its arguments.
- The **cone** of a change: each code instance that the change ended.
- The **list**: the method instances of the cone that need new code.
- A method instance of the cone that is not in the list is **kept**: its code becomes valid
  again, and it is not compiled.

## 3. The decisions

Each decision is proposed by the assistant.

1. **The list comes from the data that Julia stores.** A method instance of the cone is in the
   list when its ended code names a method instance of a changed method, names code of the cone
   that the compiler can run at compile time, or holds a copy of code of a member of the list. A
   copy shows in the debug information, or in a name of code with stored source. The list takes
   both. *Rejected:* a mark that the compiler writes for each kind of read. It needs a change of
   the compiler and new images. It can only make the list shorter.
2. **The child and the holder each compute the list, with one function.** No new data goes from
   the child to the holder. *Rejected:* a list in the file of changes. It is a new payload, and
   an address of the child is not valid in a process that loads a stored file.
3. **A compiler child ends the cone as today, and then makes the kept code valid again.** The
   stock walk runs at each definition of the apply. After the apply, the child computes the list,
   writes the open last world into each kept code instance, and puts it back in the lists of the
   callers of its callees. This comes before the inference, so the inference of a member of the
   list finds its kept callees valid.
4. **A holder does the same between the install and the check of the new code.** The install of
   a file of changes ends the cone in the holder. The stock check of the new code of the file
   comes after it. The holder of the study runs these steps itself, as
   `changes_install_restored!` does, with the keep step between them. *Rejected:* an install
   with no walk. It needs a change of Julia.
5. **A jump at each old entry.** For each member of the list with old machine code, and for each
   method instance of a changed method with old machine code, the holder writes a jump to the new
   machine code of the file. It writes through `/proc/self/mem`.
6. **A test of the summary, with a safe way back.** A member of the list keeps its callers only
   when its new code has an equal summary, the same form of the call, and machine code. If not,
   its callers, and their callers, are not kept: they stay ended and get new code as today.
7. **What a child compiles.** The recorded calls of the parts that have no valid code after the
   keep step, as the rule of H7 says, and each member of the list with old machine code. A kept
   caller can call that old machine code, so the new code must be in the file.
8. **The reached parts stay those of today.** A part is reached when the change ended the code
   of one of its recorded calls, before the keep step. A kept call can arrive in changed code
   through a jump, so the part must run.
9. **A task of an old world gets the new code.** A jump is valid for each world. This follows the
   statement of the owner "one version of a function in a process". No code of the project runs
   in a holder at a load, and a part is a fork that starts after it.

## 4. The steps

Each run is the run of the improvements plan (`drive.py server` with
`config-platform-folders.json`, the store, only the reached parts, the level 1 of optimization,
each core, the parts at one time), in one job of `bounded-run`. An option `--stop` of
`holder_tree.jl` turns the stop on.

### S1 The base runs

1. One run with an empty store, and one run with the full store, with no stop.
2. **The check:** the numbers repeat those of section 5.

### S2 The stop in a compiler child

1. A function makes the list from the cone, as decision 1 says. It is the count of the first
   probe (`count_cone!`), with one result in place of three.
2. With `--stop`, a child makes the list after its apply, keeps the other code of the cone
   (decision 3), marks what decision 7 names, infers, tests the summaries (decision 6), and
   writes the file.
3. The child writes its facts: the size of the cone, of the list and of the kept code, the
   members that the test of the summary did not pass, the marks, the code instances of the file,
   and its times.
4. **The check:** the facts of the children of B1, B2, W1 and W2. The file of each has only the
   code of the list and what the recorded calls need. No part runs in this step.

### S3 The stop in a holder

1. With `--stop`, a holder takes the world before the load, loads the file, installs it, makes
   the list, keeps the other code of the cone, runs the stock check of the new code, and writes
   the jumps (decisions 4 and 5). Where decision 6 does not hold, it ends the callers again.
2. The holder writes its facts: the list, the kept code, the jumps, the pages that the jumps
   made private, the members with no new machine code, and the valid code of the file.
3. **The check:** the list of each holder has the size of the list of its child. Each new code
   instance of the file is valid after the load. No member of the list is without new machine
   code.

### S4 The kept code is correct

1. Each part of each worktree passes before and after its change, as in each run of the study.
2. One run with an option `--check-stop`. A child makes the list, and then does not keep: it
   infers the whole cone again, as the child of today does. For each method instance that the
   stop keeps, it compares the new code instance with the old one: the summary, and the optimized
   source when the old one has stored source. Two sources are equal when their statements are
   equal, with a code instance taken as its method instance.
3. **The check:** no kept method instance has a different summary or a different source. A
   difference is a case that the rule does not cover. Then the plan stops, and the report names
   the case.

### S5 The measure

1. Two runs with the stop: one with an empty store of its own, and one with that store full.
2. The measures are those of section 5, and for each compiler child its time, its processor
   time, its peak and the code instances of its file.
3. **The result** is a table of the stop against the base of S1 and against the stock way.

### S6 The record

1. The study gets the result: `documentation/study/one-server/equal-summary/README.md`, the
   guide of the probe (`holder-tree/README.md`), and the records of the runs.
2. This plan gets the result of each step and the facts found in the work, and moves to
   `plan/done`.

## 5. The measures and their bars

The numbers of the base and of the stock way are those of the improvements plan (1 MB = 1,024
kB). Each run of this plan measures the same things.

| The measure | The stock way | The base: the tree with five improvements |
| --- | --- | --- |
| The edit to the last result, W0 / W1 / W2 | 56.4 / 26.1 / 113.9 s | 2.0 to 2.1 / 17.5 to 18.0 / 34.6 to 35.1 s |
| The three worktrees are ready | 284.6 s | 12.5 to 13.2 s, and 84.5 s for the first setup after a commit |
| The peak of the sum of Pss, setup / after the edit | 8,613 / 12,033 MB | 3,047 to 3,273 / 5,633 to 5,846 MB, and 7,165 MB in the first setup |
| The sum of Pss at rest | 8,585 MB | 903 to 929 MB |
| The processor time, setup / after the edit | 946 / 301 s | 23 / 199 to 203 s, and 384 s in the first setup |

The count of the first probe says what the stop can change:

| The change | The cone, with the changed methods | Need new code | With old machine code, of the ended ones |
| --- | ---: | ---: | ---: |
| B1 | 7,016 | 44 | 21 of 2,949 |
| B2 | 21,272 | 3,393 | 979 of 6,784 |
| W1 | 8,445 | 153 | 79 of 3,502 |
| W2 | 49,676 | 9,395 to 9,687 | 1,913 of 13,514 |

## 6. What can stop the probe

When one of these is true, the work stops at that step, and the report says what Julia must
change. The plan gets no new step for a way around it.

- The stock check of the new code of a file refuses code that names kept code.
- A member of the list has machine code that is shorter than the jump, or an image has more
  than one copy of a function for different processors.
- The test of the summary fails for many members, so the way back of decision 6 ends most of the
  cone again.
- The check of S4 finds a kept method instance with different code.

## 7. Not in this plan

- The mark of the compiler for each kind of read, and each other change of Julia.
- The code of the product in `src/`.
- A change of a signature, a deleted method, and a change of a binding or of a type: the stock
  walk stays for them.
- A write of a jump while a thread runs code of the project.
- The whole platform suite, and the suites of the domains.
