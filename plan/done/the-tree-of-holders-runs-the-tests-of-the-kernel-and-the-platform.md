# The tree of holders runs the tests of the kernel and the platform

> **Status (2026-12-17): done. Approved by the owner on 2026-12-15 ("yes, implement the plan"). T1 stopped three times
> by section 5. The faults of the first stop are repaired by the plan of the complete record. The owner
> approved the rule of the second stop, and gave a second rule for a new recursion ("yes, write the
> rule and continue with T1"). The third stop was the first replay, which lost the bar of 80 %, mostly because
> of loops that `main` of projectured no longer has. The replay with the new apply holds the bar, so T1 is done.
> T2 to T5 are done: the bar of T5 holds in each measure.**

The map is [edit-to-result.md](../../documentation/design/edit-to-result.md). It says which process
does each step from a saved edit to a test result, and what is missing. This plan builds what is
missing for the first use in daily work.

## 1. The goal

A person or an agent works in a worktree of projectured-julia and asks for test results. The
request does not change. The tree of holders answers it, in the edit loop and before a land:

```bash
tool/run-tests.jl --tree --only widget ProjecturedPlatformTest test_platform   # the edit loop
tool/run-tests.jl --tree ProjecturedPlatformTest test_platform                 # before a land
```

**The bar:** the tree is better than the cycle of today in each measure: the time from the edit to
the last result, the memory of all worktrees, and the processor time. Each result is that of a
new process that loads the same files.

**The decisions of the owner** that this plan stands on:

| Date | Decision |
| --- | --- |
| 2026-12-12 | "we need to beat the stock method in every measure" |
| 2026-12-13 | "correctness is important" |
| 2026-12-15 | The run before a land uses the tree too: "I want to make the test before a land be faster, the CI on GitHub runs the normal test run anyway". |
| 2026-12-15 | "yes, kernel and platform first". The domains and the omnet IDE follow in later plans. |

## 2. The facts

From the map and the study:

- The probe reads the kernel files only, evaluates new text, and deletes nothing. It makes one edit
  in each worktree. It ran 10 parts of the 306 of the platform suite, and no whole suite.
- A run of the whole platform suite takes 11.1 minutes today (the median of 4 runs, 8 cores). Its
  parts take 2,243 s together, of which 2,070 s are compile.
- In the month before 2026-12-15, 268 commits on the first-parent line of `main` changed a `.jl`
  file of the kernel, the platform, or their two test packages.

Found for this plan on 2026-12-15:

- **F1. The apply of `src/` can not run in a holder as it is.** It needs, for each method, the place
  of the top-level expression that defined it: to delete a method whose expression left, and to
  find what a macro defined. `src/runtime.jl` keeps this place in a table that only a load from the
  sources fills. A holder loads package files, and a method from a package file has no place.
- **F2. A commit of Julia that solves F1 exists.** `d17f1c03a7` of the branch `merged-next` gives
  `Method` the fields `toplevel_file` and `toplevel_line`. The branch `image-levels`, which the
  tree uses, does not have it.
- **F3. A fork of a holder sees the files of the holder, not those of its worktree.** Each worktree
  runs at one neutral path, in a sandbox of its own (`julia-worktree run`). Many test parts read
  files there. The probe did not show this, because its worktrees were folders with kernel sources.
- **F4. A fork can enter the sandbox of its worktree.** A test in a job of `bounded-run`: a process
  with no sandbox makes a fork, and the fork enters the namespaces of a waiting `bwrap`. It took
  0.4 to 0.5 ms. The fork then saw the files of that worktree, and the parent and the other fork
  saw their own. A process that is itself in a sandbox can not do this: AppArmor refuses it. The
  test used Python. A fork of Julia is not tried.

## 3. The design

### 3.1 The parts

| Part | Where | What it knows |
| --- | --- | --- |
| the holder, the compiler child, the keep of correct code, the store | `src/` of CompilerServer.jl | packages, sources, calls. It knows no test. |
| the runner of the tests | `test/kernel/runner/` of projectured-julia | test parts, limits, results. It asks a holder to run a call in a fork. |
| the places of the methods | one commit of Julia, on top of `image-levels` | |

A holder answers these requests: make a holder below this one, compile the difference to a folder,
load a file, run a call in a fork, give its memory, stop.

### 3.2 One edit

1. The runner asks the holder of the worktree for the parts of the request.
2. When the files differ from those of the holder, a compiler child applies the difference with
   the apply of `src/`, keeps the code that stays correct, compiles the calls of the use lists
   that have no valid code, and writes one file.
3. The holder loads the file.
4. Each part runs in a fork, inside the sandbox of the worktree and under the limits of the job
   that asked. It writes its result, and the calls that it had to compile go into its use list.

### 3.3 The decisions of this plan

Each one is a proposal that the approval of the plan approves.

- **P1. One root for a machine.** It holds each package of the repository that the two test packages
  load. That includes the console, the JSON and the PDF packages, which the platform tests use. An
  edit in one of them is applied too, but their own suites run as today.
- **P2. Many edits.** A holder loads each new file on top of the last one. When it has more than
  1 GB alone, a new holder starts from the holder of the commit, with one file of all the edits of
  the branch. This work runs when no request waits.
- **P3. The work starts at a request,** not at a save.
- **P4. The place of a method comes from Julia** (F2), and not from a second load of the sources for
  each commit. The process that defines a method knows its place, so the method carries it. With
  a Julia that has no such field, `src/` keeps its table.
- **P5. The root runs outside a sandbox,** on a checkout of its own at the neutral path. Each fork
  enters the sandbox of its worktree (F4) before it reads a file. A part has no network, because
  that sandbox has none.
- **P6. The parts that run.** The edit loop runs the parts that the edit reaches, among those that
  the request names. A request with no `--only` runs each part of the suite.
- **P7. The Julia.** The tree uses a Julia of its own: `image-levels` with the commit of P4, in a
  new folder. The default Julia and the folder `julia-image-levels` do not change.
- **P8. An edit that the tree can not take** runs as today, in new worker processes. The output
  names the reason.
- **P9. The option `--tree` is asked for.** With no `--tree`, the runner works as today.

## 4. The steps

The work is on a branch `tests-in-the-tree` of CompilerServer.jl and of projectured-julia, each in
a worktree, and on a local branch `definition-places` of Julia. Each Julia run is a job of
`bounded-run`.

### T1 Real edits

1. Julia: put the commit of F2 on top of `image-levels`. Run the Julia tests `worlds`,
   `precompile`, `Compiler`, `atomics` and `cmdlineargs`, and compare with `image-levels`.
2. Move the holder, the compiler child and the keep of correct code from the study into `src/`,
   with no name of a test. Give each a test in `test/` on a small package.
3. The compiler child uses the apply of `src/`, for each tracked package of the root.
4. A fork of a holder enters the sandbox of a worktree. A test shows that two worktrees at the same
   time each read their own file at the neutral path.
5. Replay the states of the newest 100 of the 268 commits, in order. For each state, record: a file
   took it, or the reason why not. The replay ends at the 21st state that no file took, because the
   bar is then lost. (The plan had all 268. The owner asked on 2026-12-15 whether that takes
   forever. An estimate gives about 3.5 hours for 268 and about 1.5 hours for 100, and T2 needs
   100.)
6. At every tenth state that a file took, and at the last one, compare the program with a fresh
   load of the same sources (`src/oracle.jl`).

**The bar:** a file takes at least 80 % of the states, and no comparison shows a difference.

#### T1: the state at the stop (2026-12-15)

Points 1 to 3 are written. Points 4 to 6 are not started.

**Point 1, the place of a method.** The branch `definition-places` is built in
`workspace/julia-definition-places`. F2 was only partly right: `d17f1c03a7` sets the place in the C
evaluation, and in this Julia `JuliaLowering` evaluates the forms of a file itself, so each method
had an empty place. Two more changes are in the branch, as a part of P4:

- `JuliaLowering/src/eval.jl` and `hooks.jl` set the place of each form of the source before they
  expand it (`jl_set_toplevel_place`). An `@eval` keeps the place of the form that runs it.
- A module under a docstring comes back from a macro as an expression. Its forms set the place too.

A small package shows the right place for each kind of method, with one exception: a `struct` in a
documented module gets the line of its first field. That line is lost before the evaluation, in old
code of Julia. The root corrects it at its start (`settle_places!`): each place becomes the first
line of the source expression that contains it. **The Julia tests of this point did not run.**

**Points 2 and 3.** `src/keep.jl` is the keep of correct code, `src/holder.jl` the holder, and
`src/compiler_child.jl` the compiler child, which uses the apply of `src/`. The test is
`test/holder.jl`, on the two packages of `test/packages/HolderTree`. It is not yet a part of
`test/runtests.jl`. A holder takes the edits one after the other, and after each one the results
and the digest of its program are compared with those of a new process. `test/runtests.jl` did not
run after these changes; the package loads with the default Julia too.

| Step of the test | Alone, from a new root |
| --- | --- |
| 1 the body of a function | right |
| 2 the body of a function that a macro call fills | right |
| 3 a comment | right |
| 4 a constant that kept code read | **wrong** (fault 1) |
| 5 a new method | right |
| 6 a deleted method | right |
| 7 a new field of a type | right; **wrong** after the steps 1 and 5, or 1 and 6 (fault 3) |
| 8 a new export | refused |
| 9 a method moves to a new file | **wrong** (fault 2) |
| 10 the methods of a loop | refused |
| 11 a new function and its caller | refused |
| 12 no change | right |
| 13 the body of step 1 again, after step 1 | refused |

A refused edit runs as today (P8), so it costs time and gives no wrong result. The steps 8, 10 and
11 evaluate the loop `for … @eval` of the test package again. A file takes such a statement only
after the check of the written pages, and that check does not run in a holder. Step 13 is the
refusal `A2`: the second edit of one function finds another method in the program than the trial
expects. Both belong to the points 3 and 5.

**The three faults.** The study did not find them: it changed bodies only, and each of its
worktrees took one edit.

- **Fault 1: a global that the own source of a method names.** `read_limit() = LIMIT` stores no edge
  for `LIMIT`. Julia finds such a method by a scan of its source
  (`invalidate_method_for_globalref!`, `bindinginvalidations.jl`). The keep reads the edges only
  (`scan_edges!`), so it keeps the code, and the program gives the old value.
- **Fault 2: a method that leaves one file and comes back in another.** The apply deletes the old
  method, and then evaluates the new one. The keep takes the two as one changed method, because
  their signatures are equal. Julia notes the method in the place of another one only when the new
  one replaces a method that is valid (`note_replacement`, `gf.c`). So a run at compile time of a
  kept caller still calls the old body, and the new code holds the old value.
- **Fault 3: an edit on top of an edit.** A kept caller names in its edges the old code instance of
  a callee that got new code. When a later edit ends that new code, Julia ends only the callers
  whose edges name exactly that code instance (`_invalidate_backedges`, `gf.c`). The kept caller
  stays valid, and the child does not compile the callee again. The program gives a value of an
  earlier edit.

**The repair has a plan of its own:**
[the record of a code names all that the compiler used](../done/the-record-of-a-code-names-all-that-the-compiler-used.md).
I first proposed one rule for each fault. The owner asked why the compiler does not keep track of
all that it used, and said "yes, write the plan for the complete record". That plan also has a
fourth fault, a constant that a module imports by name. T1 continues when that plan is done.

#### T1: the second stop (2026-12-15)

The plan of the complete record is done, and the owner accepted its cost ("yes, accept the cost and
continue with T1"). Two facts for point 3:

- **The root records what each top-level expression used** (`0c33333`), in 20 s one time. A child then
  evaluates only the expressions that the edit touched. The apply of B1 takes about 10 s in place of
  154 s. W2 still takes about 160 s, in the rule of the writes and in the check of the order.
- **The chains of `test/holder.jl` now also take edits out**, so one function changes two times or more.
  The test of before made each edit one time in a chain, and no chain changed a function again.

The new chains showed four faults. Three are repaired:

| Fault | Cause | Repair |
| --- | --- | --- |
| The child refuses the second edit of a function | A replaced method keeps an open entry in the method table, so the apply finds two methods for one expression | The apply reads only the methods that dispatch finds (`rc_each_current_method`) |
| The child fails when a method moves to a new file and back | The child closes the entry of a replaced method, and the file did not say so. In the holder the old method came back when the new one went | The file names each closed entry (`changes_closed`) |
| A caller stays valid when a deleted method comes back | The keep took the method for a replaced one, because an older method with its signature exists | A method that was gone before the change is not replaced by it (`find_gone`) |

**The fourth fault is the reason of the stop: a value that the child computes with an old body.**

```julia
scale(x) = x * 3                      # the edit makes it x * 2
scale_more(x) = scale(x) + 1          # kept: the summary of scale is equal
list_results() = [scale_most(3), …]   # new code: the compiler runs scale_most(3) and stores the value
```

The compiler child infers `list_results` again, and the compiler runs `scale_most(3)` at compile time. The run
goes through kept code to the old entry of `scale`. A holder has a jump there. A child has none,
because the new machine code does not exist yet. So the child stores a value of the old body in the
file. With 40 chains and the start value 1, 9 of 318 steps give a wrong result, and each one is of this
kind. The 4 chains of `test/runtests.jl` do not show it. The fault needs no second edit: it needs
machine code of the old body, which the first root of the small test does not have and a root of
projectured has.

**The count on projectured.** A value is doubtful when the function that ran can reach kept code:

| Edit | New code with a value of a run | With a doubtful value | Kept functions that these runs reach |
| --- | --- | --- | --- |
| B1 | 3,247 | 0 | 0 of 7,010 |
| W1 | 3,247 | 0 | 0 of 8,343 |
| B2 | 3,786 | 4 | 3 of 18,531 |
| W2 | 3,411 | 4 | 38 of 48,352 |

The first column counts the code of the process that no image holds, also that of the compiler server.
No test part gave a wrong result for these edits.

**A try that does not work.** The child can hide the machine code of kept code and of old bodies while it
infers, so a run compiles the kept source again. All pairs and 100 chains of the small test are then right.
On projectured the child of W2 aborts: "Attempting to register CodeInstance that was already added to
JIT!". The JIT registers each function of an image that new code calls, and it refuses to compile such a
function again. That way needs one more change of Julia. It is not in the code.

#### T1: the two rules (2026-12-15)

The owner approved both ("yes, write the rule and continue with T1"). Neither needs a change of Julia.

**The rule of the runs.** The record names each function that the compiler ran (the list `values` of the
trace). After its inference, the child asks for each new code instance: did a run start in a function that
can reach kept code? If yes:

1. The kept functions that the run can reach end in the child, and get new code there. Their kept
   callers stay, and the test of the summaries compares the new code with the old one for them.
2. The new code that names one of them ends, and each new code that depends on it.
3. The child infers again, and asks again, until no such run is left.

A holder does not need the rule: the jumps lead each run to the new bodies. So the file does not name
these functions, and the holder keeps their old code. The generator of a method that the change defined is
a run too.

**The rule of a new recursion.** The owner described the fault in an answer to a question about the stop:
an edit can make a new cycle of calls, when a new body calls back into a kept caller. Inference then reads
the old summary of the kept caller, and the effect `:terminates` stays true. The keep looked for cycles in
the old code only.

```julia
callee(x) = x > 0 ? 1 : 2               # the edit makes it: x > 0 ? 1 : caller(x)
caller(x) = callee(x)                   # kept: the summary of callee is equal
user(x) = (caller(x); 5)                # kept: user(0) gives 5, and must give a StackOverflowError
```

So the child also looks for cycles in the code of now: the new code and the kept code. When a cycle holds
both, its kept members go into the list, with each rule of a member, and the new code that names them
ends. The child infers them all together. The holder can not see the cycle before it keeps code, so the
file names these members, and the holder puts them into its list too.

**The order in the child:** infer, infer what the exit would infer, look for new cycles, test the summaries,
look for runs through kept code. Each one that ends code starts the next round. Each round ends kept code or
is the last one, so the rounds end.

**The inference of the exit.** The exit of the child infers a little more than the child asked for: the
instance that the runtime compiles in the place of another one, and the code that only a compile ahead of
time asks for. The questions did not see this code. On projectured, 1 code instance of B1 and 16 of W2 with
a value of a run were in the file with no question. So each round does this inference itself, with the
function of the exit. No code of the four files is unchecked now.

The wide test ran again with this inference: all pairs and 40 chains, and 100 chains with another start value.
A file took 1,093 of the 1,114 steps of the chains, and each result is right (391 and 841 checks). The
refused steps are changes that a file does not carry. The suite of CompilerServer passes: 512 checks and
the 105 of the tree of holders with the new Julia, and 510 with the default Julia, which can not run a tree.

**Done (2026-12-15), in `src/rounds.jl`.** The small test got an edit that makes a new recursion, and an
edit with a new generated function whose generator runs kept code. Each of the three faults shows in the
test without its rule. With both rules, all pairs of edits and 100 random chains are right (1,036 checks).
The wide test found one more fault, and it is repaired:

- **A method that came and went with the edit.** The apply evaluates an expression again, sees that the new
  method equals the old one, and takes the new one out. The keep took this method for one of before the
  edit, and the child stopped with an error. `find_changed` now reads only methods of before the edit.

**The four edits of the study on projectured.** Each edit ran on a holder of its own with 8 cores, and other
jobs ran on the machine. All 50 results of the sample parts are `done`. "Apply" is the time from the request
to the last evaluated expression. The columns after it are parts of the time of the child after the apply.

| Edit | apply | inference of all rounds | rounds | kept functions with new code | new cycles | the questions | inference of the exit |
| --- | --- | --- | --- | --- | --- | --- | --- |
| B1 | 9.7 s | 3.1 s | 1 | 0 | 0 | 0.11 s | 0.13 s |
| W1 | 17.5 s | 3.5 s | 1 | 0 | 0 | 0.11 s | 0.25 s |
| B2 | 21.4 s | 4.4 s | 2 | 3 | 0 | 0.39 s | 0.13 s |
| W2 | 165.2 s | 8.2 s | 2 | 38 | 0 | 0.45 s | 0.28 s |

Before the rules the inference took 2.8, 3.0, 3.7 and 5.0 s, in a run with 16 cores and less load. The long
apply of W2 is not a part of the rules: to test an expression again in its old place, the apply deletes each
newer method one by one. For W2 these are 47,385 methods, and they take 118 s.

**A limit that both rules have.** They follow the calls that a record names. A function whose author
declares its effects (`Base.@assume_effects`) can run a call that the compiler did not resolve, and no
record names such a call.

#### T1: point 4, a fork enters the sandbox of its worktree (2026-12-15)

Done. The fork must enter the sandbox before `jl_reinit_forked_child`: that function starts the thread
that takes the signals, and Linux lets only a process with one thread enter a user namespace. A
test runs two worktrees at the same time, each with other edits and in a holder of its own. Each compiler
child and each call read the files of its own worktree at the path of the tree, with no network, and each
program is that of a new process.

#### T1: points 5 and 6, the replay (2026-12-16)

**The bar is lost.** The replay ended at state 38 of 100, with 17 states taken and 21 refused. The bar allows
20. It ran on commit `df1ae68` in 1 h 47 min, with 8 cores.

**Why the states were refused:**

| Reason | States | On `main` of projectured now |
| --- | --- | --- |
| only loops at the top level: loops that pass names between modules, loops with `@eval`, and a loop that exports all names of a module | 16 | gone from `source/` and `package/`; two loops of these states stay in test files (`TaskVerbsTest.jl`, `BuildEditorTest.jl`) |
| the docstring of a module, and loops | 2 | stays: 9 of the 100 commits change the docstring of a module |
| a new module in a test file that exists, and loops | 1 | stays: 1 of the 100 commits |
| a text before `using Test` at the top of a test file, and a loop | 1 | stays |
| the program of before the edit has a method that a later expression overwrites | 1 | correct: the commit repairs exactly this fault |

97 of the 100 commits are from before `8982cf753`, the commit that took the last loops out. With no loops,
5 of the 38 states stay refused, which is 13 %. This is a count from the reasons, not a run.

**What worked:**

- Each of the 190 runs of a sample part passed: the 10 parts ran 19 times, before and after the small edit.
- The list of the records that name no valid code is empty at the comparison.

**The time** of the compiler child for the 17 taken states is 32 s in the median, with a maximum of 165 s. The
apply is 26 s of it in the median, with a maximum of 150 s. For the small edit on 9 of these holders, the
load ended 31 s after the edit, and the last of the 10 parts 41 s after it. The plan
[the apply evaluates only what an edit touched](../done/the-apply-evaluates-only-what-an-edit-touched.md) is for this
time. It is written and not approved. It comes before T2, and it repeats the replay with the new apply.

**The comparison with a fresh load** ran one time, at commit `0fe860225`, the 10th taken state. Each program has
45,887 lines of the digest. 32 of them differ in addition to the 9 names that also differ between two fresh loads:

1. **A fault of the holder: a kept method had its old line.** An edit changed one constructor of the type
   `TaskStreamLines` and moved the type from line 473 to line 608. The compiler child kept the 14 other
   methods of that expression and gave them the new line. The file of changes did not carry it, so the holder had
   the old line. A later edit finds the methods of an expression by this line, so it would not find them.
   **Repaired:** the list of the moves in the file holds the places of each kept method (`rc_take_places!`).
2. **No fault: the digest compared a line that it must strip.** The expansion of `@test` can hold the text of its
   call in a vector. Two test functions moved by 23 lines, and only that text differed. The digest now
   strips the lines in a vector too.

**The test of the repair** has two new edits: a constructor of a type that moves, and a deleted constructor.
With no repair, the first one gives the old line, and the child refuses the second one. The digest now also holds
the line of the text of each method. It leaves out the constructors inside a `struct`: a default one has no text,
and the apply gives it the line of the first field in place of that of the `struct`.

The new edits showed one more thing: code in the list with no reason (`keep_unexplained`), also 6 times in the
replay. The code was compiled again, so the result was correct. The cause: the apply defines a method again
with the same code, Julia ends the code of its callers, and then the apply puts the old method back. This cause
now has a count of its own, `keep_redefined`.

**A known limit:** a test function that an edit only moves keeps its old line in the text of a failed `@test`. The
code is not compiled again for this. Pass and fail are correct.

**The tests with the repair pass** (`holder-test`, 18 min, 8 cores): 403 checks with the pairs of two edits and 40
random chains, 850 checks with 100 other chains, and the suite of CompilerServer with both Julias. In the two wide
runs, the tree took 1,182 of 1,213 steps, and no program differs from that of a new process.

**The stop.** A bar does not hold, and the comparison showed a fault of the holder. So T1 stops here. The replay
runs again in step A7 of the plan of the apply, when the owner approves that plan.

**T1 is done (2026-12-16).** The replay ran again with the new apply: a file takes 62 of 77 states, which is 80.5 %.
20 other states are refused only because of loops that the rule of the sources removed, and 3 states have no root before
them, because their commits do not load. The six comparisons with a new process show no difference of the program. The
reasons and the times are in step A7 of [that plan](../done/the-apply-evaluates-only-what-an-edit-touched.md).

### T2 Many edits in one worktree

1. The holder takes file after file, and P2 replaces it at its limit.
2. The small edit of the study runs after 1, 10, 50 and 100 states of the replay. Record its time,
   and the memory that the holder has alone. The limit of this memory belongs to this step, and no
   longer to the plan of the apply (the word of the owner, 2026-12-16). A first measure: a holder has
   40 MB alone at its start, and about 190 MB after ten commits of projectured.

**The bar:** the small edit takes at most 20 % more time after 100 states than after 1. A
replaced holder has the same program as the one before it, by the comparison of T1.

#### T2: the test of a replaced holder found a fault of the apply (2026-12-16)

`test/holder.jl` now ends each chain of edits with a replacement: a new holder of the root takes all the edits of
the chain in one file, and its program must be that of a fresh process. The first run of 30 chains failed in two of
them. The smallest case, in one file of changes:

```julia
kind_of(x::Integer) = "integer"                  # the edit deletes this method
kind_of(x::Float64) = "float"                    # the edit adds this method
const KINDS = [kind_of(1), kind_of(1.5)]         # later in the load order, not changed
```

A fresh process gives `KINDS = ["any", "float"]`. The tree gave `["integer", "float"]`.

**The cause is older than the plan of the apply.** The apply paired the deleted method with the new one, as one
changed expression. It deleted an old method at once only when the new expression had the same signature, and each
other one at the end. So `KINDS` was evaluated while the deleted method was still there. An edit of one line shows
the fault too: `const KindShape = Point` becomes `= Span`, and a method for `KindShape` has the old type until the
end.

**The repair (`afafeda`), three rules:**

- an old method whose signature no changed definition writes again leaves with the removals, before the first
  evaluation;
- each other old method leaves after the last change that names it;
- a changed definition that passes another expression of the load order counts as a moved one, so the check of the
  load order decides about that expression.

Four new edits of the test show the rules. **The whole check passes:** 1,039 tests of the small holders with 100
chains, 510 and 512 tests of the suite with the two Julias, and the four edits of the study with 0 results that
differ. The code on `main` has the same lines, so `refresh` and each file of changes have the
fault too. No run on `main` shows it yet.

#### T2: 100 states on one holder (2026-12-16)

One holder took the 13 real commits of the states 67 to 79 of the replay, forward and back, until it had 100 states.
No state was refused, and a state took 13.4 s in the median, from the edit to the load. After some of the states, the small edit of the study ran on a holder below it, with the 10
sample parts:

| States | The edit to the load | The edit to the last result | The memory that the holder has alone |
| --- | --- | --- | --- |
| 1 | 8.65 s | 15.68 s | 222 MB |
| 10 | 8.64 s | 15.61 s | 247 MB |
| 25 | 9.02 s | 16.09 s | 319 MB |
| 50 | 9.34 s | 16.37 s | 555 MB |
| 75 | 9.39 s | 16.44 s | 763 MB |
| 100 | 9.82 s | 17.16 s | 985 MB |

**The first half of the bar holds:** the small edit takes 9 % more time after 100 states than after 1. The bar allows
20 %.

After 25, 50, 75 and 100 states, the program was compared with that of a new process. Only the known kinds of lines
differ (step A7 of the plan of the apply), and no record of valid code names ended code.

**The second half of the bar holds too.** The long chain ended just below the limit, so a shorter chain ran with a limit
of 250 MB. After 10 states, and again after 11, a new holder of the commit took all the edits in one file. It has the
program of the holder before it: one line of 47,376 differs, a test with a macro that makes a new value for each
expansion. The one file took 33 to 48 s, while the old holder still answers requests.

**The limit of P2 stays 1 GB.** A state takes 4 MB in the first 25 states and about 9 MB later, so a holder reaches the
limit after about 100 states.

### T3 Whole suites

1. Record the calls of each part of both suites, the fast and the slow ones.
2. Prepare the root with all these calls. The 10 parts of the probe needed a child with a peak of
   7.4 GB. So the preparation works in groups of calls, one child after the other, each with a peak
   of at most 8 GB.
3. Run both suites in the tree and in a normal run, at the same commit. Compare the result and the
   counts of each part.
4. Do the same after the small, the medium and the large change of the study, and after ten states
   of the replay that T3 chooses before its first run.
5. Run a new test and a changed test two times. The second run must not compile the code of the
   first.

**The bar:** each part has the result and the counts of the normal run. The whole platform suite
takes less time, less memory at its peak and less processor time than the normal run, after each
of the three changes.

#### T3: both suites after each change (2026-12-16)

Both suites have 398 parts, 92 of the kernel and 306 of the platform. Their lists have 70,043 different calls. The normal
run is the runner of today with warm package files of the commit. Both ways ran on 8 cores, on the same evening. The
time and the processor time go from the edit to the last result, and the memory is the largest sum of Pss of all
processes of the way:

| Change | | Time | Processor time | Peak memory |
| --- | --- | --- | --- | --- |
| none | normal | 1,243 s | 3,334 s | 12,058 MB |
| | tree | **75 s** | **238 s** | **6,690 MB** |
| small | normal | 768 s | 2,748 s | 14,570 MB |
| | tree | **80 s** | **258 s** | **7,306 MB** |
| medium | normal | 766 s | 2,725 s | 15,023 MB |
| | tree | **92 s** | **280 s** | **7,721 MB** |
| large | normal | 763 s | 2,587 s | 14,889 MB |
| | tree | **313 s** | **1,263 s** | **14,220 MB** |

After the large change, the child works for 221 s: it compiles 3,715 calls and 915 more functions that kept code calls.

**The preparation of the tree** runs one time for each root. It takes 824 s and 2,140 s of processor time, with a peak of
6,722 MB for the whole tree. It needs 26 children, and the largest has 6.1 GB. A fork then compiles about one call of a part
in place of 176.

**Two changes of the child were necessary.** The first run of T3 lost the memory after the large change, with 15,621 MB:

- **A limit for the calls of one child** (`94026fd`). A child compiles at most 2,500 calls and says how many are left.
  The holder loads its file, and the next child takes the next calls.
- **The inference works in groups of 400 functions** (`c01b549`). After 3,717 functions a child had 13.2 GB, of which
  only 1.2 GB were in use. The rest was free memory that the C library kept. Now the child gives it back after each
  group.

**A new test and a changed test** (point 5): the first run compiled 17 and 25 calls. The second run compiled 0, and took
0.07 s and 0.9 s.

**The results of the parts.** 398 parts ran four times each way. These differ, and the kept code is the cause of none:

| Part | What differs | The cause |
| --- | --- | --- |
| `test_supervised_runs` | 3 or 10 checks fail, in both ways | The system has no free watch for a file: VS Code has 65,289 of the 65,536. So Revise fails |
| `test_build_editor` | 37 pass and 1 broken in the tree, 38 pass in the normal run | The test skips a check when the process has the platform. One root has both test packages |
| `test_task_work_item` | 1 check fails in some runs, in both ways | A stop that comes directly after the start of a task gets lost. A fault of projectured |
| `test_kernel_frame_guards` | 1 check of a time fails in some runs | With warm code it fails in 19 of 56 normal runs, and in 5 of 48 runs in the tree |
| `test_feed_frame_guards` | 1 check of a time failed one time, with the ratio 3.12 and the limit 3 | 0 of 48 in the tree and 0 of 56 in normal processes. Another job of mine ran beside it |
| `test_file_change_store` | 1 check failed one time | 0 of 144 in the tree and 0 of 160 in normal processes |
| `test_task_list_pane` | 1 error after ten states in the tree | The stop that gets lost, as in `test_task_work_item`. 1 of 48 in the tree and 4 of 52 in normal processes |

**After ten states** (2026-12-17, point 4). T3 chose the states 67 to 76 of the replay before its first run: ten
real commits that follow one another. T2 had shown that a file takes each of them. One holder took them one after the
other. The time from the edit to the program in the holder was 23 s in the median, with 63 s for the first state and 14 s for the
shortest. Then both suites ran, 390 parts at the commit `c4bd737bc`. The normal run started from warm package files
of the state before:

| | Time | Processor time | Peak memory |
| --- | --- | --- | --- |
| both suites, normal | 933 s | 3,120 s | 13,822 MB |
| both suites, tree | **160 s** | **636 s** | **8,071 MB** |

387 of the 390 parts have the result and the counts of the normal run. The others are `test_build_editor`,
`test_kernel_frame_guards` (1 check failed in the normal run) and `test_task_list_pane`, with the causes of the table.

**A library of changes must stay on the disk while a holder has its code.** Julia reads the line of a stack frame from the
file. The measure scripts of T3 deleted the libraries after the load, and a stack trace then had no line of the
test. The tree of T4 keeps them.

**T3 is done (2026-12-17).**

### T4 The daily command

1. `tool/run-tests.jl --tree`, with the limits of time and memory of each part, the records and the
   summary of today.
2. The life of the tree. Each row gets a test:

   | Event | What happens |
   | --- | --- |
   | the first request | the tree starts as a job of `bounded-run` of its own |
   | a request of a new worktree | a holder of its commit, or the nearest one with the difference |
   | `main` moves | the next request of a worktree at the new commit makes its holder |
   | a worktree leaves | its holder ends, and its files go |
   | the machine or the tree starts again | each holder loads its files from the store |
   | a `Project.toml`, the manifest or the Julia changes | a new root |
   | the memory of the job is short | the holder that waited the longest ends; its files stay |
   | a compiler child or a holder fails | the request runs as P8 says |

3. Two worktrees work at the same time, each with its own edits, for the length of 20 requests.
4. The testing guide of projectured-julia says how to use `--tree`, and what to do when a part
   passes in the tree and fails in the CI at the same commit: it is a fault of the tree until
   somebody shows another cause.

**The bar:** each test of the table passes, and no request gives a result for other files than
those of its worktree.

#### T4: the design (2026-12-16)

**CompilerServer.jl manages the holders, and it knows no test.** `src/tree.jl` has one process for a machine. It
starts the root, gives each worktree a holder, and keeps the files of changes in a folder. The program that starts it
says where the sources of a commit are, how a process enters a sandbox, and how a root starts (`TreeHost`).

| In CompilerServer.jl | In projectured-julia |
| --- | --- |
| `src/tree.jl`: the holders, the bases, the store, the work with no client | `tool/test-tree.jl`: starts the tree, with the commits and the sandbox |
| `src/holder.jl`: a fork takes the control group, the processors, the environment and the input of its client | `test/kernel/runner/TestTreeClient.jl`: the option `--tree` of the runner |

**One request of a worktree:**

1. The client connects to the tree and says: the folder of the worktree, and the commit where it left `main`.
2. The tree gives the holder of this worktree the edits. The client waits for this.
3. The client runs each part in a fork of this holder, with the limits, the records and the summary of today. The
   holder does not change while the client is connected.
4. The client says where the lists of the calls are that the forks compiled, and disconnects.
5. When there is no client, the tree compiles these calls. The next request then has their code.

**What each decision stands on:**

- **The fork runs the worker of today.** `run_test_worker` reads its commands from the standard input. The fork gets a
  file as its input, so projectured needs no new function, and each commit of `main` works in the tree.
- **The work of a client counts for the client.** Its compiler children and its forks go into its control group and on its
  processors. So the limit of its job holds, its end ends them, and the job of the tree needs no processors of its own.
  The work with no client has the lowest priority.
- **A commit that no worktree uses goes.** Its files go to the commit below it, so the count of the processes is at most
  the count of the commits in use, and one more.
- **A new base takes only the edits while a client waits.** The calls that the lists got in the meantime compile later.
- **P6 is simpler than the plan said.** `--only` runs each part that it names. The plan wanted to leave out a part
  that the edit does not reach. The holder knows this only for compiled code, and not for a file that a part
  reads, such as the sources that a layering guard reads. `--changed` selects the parts as today.
- **The peak of a part stays empty in the record.** The peak of a fork counts the memory of its holder, and
  `--memory-from` would give each worker of today too much.

**The test** of the tree on the small packages is `test/tree.jl`: 69 checks. It shows each row of the table above: the
first request, a new worktree, a new commit, an older commit, a worktree that leaves, a tree that starts again, other
inputs, short memory, a holder that ends, a child that fails, a source that does not parse, and calls of a client.

#### T4: the runs on projectured (2026-12-17)

**A part of the suite, from a machine with no tree to the result: 73 s.** The tree started, the root loaded its packages
(52 s, with the package files on the disk), and the part ran. With no package files it was 148 s.

**Two worktrees, 20 requests each, at the same time** (point 3). Before each request, the worktree got an edit of its own: a
function of the kernel and a test part with a mark that no other state has. The part checked the mark in the program and in the
file on the disk. **40 of 40 requests were right.** A request took 26.3 s in the median (14.2 to 35.4 s), with 3 cores at a
machine load of 36.

**A run before a land: both suites, 398 parts, in 85 s** with 8 cores and a peak of 4.8 GB, at `56c67257a`. Three parts did not
pass. Two have a cause that is not the tree: `test_supervised_runs` (no watches of files are left on this machine; the normal run
has the same 10 failures) and `test_task_list_pane` (the race of T3). The third one was a fault of the tree, below.

**What these runs changed:**

- **A fork gives up its capabilities in the sandbox** (`c4d2366`). `test_filesystem_document` makes a folder that its mode
  closes, and the fork could read it: a process that enters a user namespace gets all capabilities there. T3 did not see this,
  because its root ran inside a sandbox of `bwrap`. The test of the holder has a check now.
- **A client does not wait for work that no client waits for** (`282cecb`). At first, a request waited for the compiler child of
  the base, up to 3 minutes. Now the lock of the tree is free during such a compile, and its file is loaded after the client left.
- **The inference runs in the world of the compiler** (`cd46152`). In the newest world, each child compiled a part of the compiler
  itself again. The inference of a small edit takes 0.2 s in place of 3.4 s, and the whole child 4.8 to 5.2 s in place of 8.3 s.
- **The job of the tree has 8 GB, and 14 GB only during a child that no client waits for** (`40c2b53`). The tree asks `bounded-run`
  for the room before such a child, and gives it back after it. With no room, the work waits.
- **When the job of the tree can not start, the client says why** and goes to the workers. This happened one time for real.
- **A part that the kernel ended for the memory of the job runs one more time,** after the others, as in the normal run. Ten parts
  that compiled at the same time in a job of 5 GB showed it.
- **A client waits for a tree that another client starts at the same moment.** In the first run of T5, three clients started
  the tree together, and two of them went to the workers.

**What is slow:** the first compile of 70,000 calls for a new root. It took 32 minutes beside the work of other sessions and some
requests. A part that comes in this time compiles what it calls: `test_link` took 137 s.

**What is slower than today: the first whole run on a machine that has no lists of calls.** The tree learns the calls from the runs.
With no lists, each fork compiles all that its part calls, and no fork shares that code: 389 parts took 55 minutes with 8 workers
(3 h 56 min of processor time), and 14 of them ran a second time for the memory. The normal run takes 13 to 16 minutes, because
the parts of one worker share its code. Then the tree compiled the calls in 11.6 minutes. This happens one time for a machine.

**The tree starts again from its files in 49 s** (the root of T5, with 26 files of the base and 68,000 calls).

### T5 The final measure

1. Today and the tree, on the same machine and the same day, with `main` of that day: three
   worktrees, each with the same 10 states of the replay as its edits, and the edit loop after each.
2. A run before a land in each worktree, both ways.
3. Two runs of each way.

**The measures:** the edit to the last result (median and longest), the land run, the sum of Pss at
rest and at its peak, and the processor time. **The bar** is that of section 1.

Then the tour, the map and the study name the product, this plan goes to `plan/done/`, and the
scripts of the probe that the product replaced leave the study.

#### T5: the rules of the measure (2026-12-17)

- **The base is `48e85a7aa`, and the ten edits are the states 67 to 76 of the replay.** A file of changes carries each of them.
  `main` of the day has other code, so the newest commits have a count of their own, below.
- **After each edit, each of the three worktrees runs 10 to 21 parts at the same time:** the ten parts of the sample of the study, and
  each part of the test files that the edit changed. 60 s later comes the next edit.
- **Today** is one `--stay` session for each worktree. Each session and each client has 4 cores; in the first run of the tree a client
  had 6. With more, three worktrees do not fit beside the work of other sessions. The sessions stop before the land runs, because they
  hold the cores that a land run needs. So the memory of today has no session in it during the land runs, and the memory of the tree has
  all its holders.
- **The sessions poll the files** (`JULIA_REVISE_POLL=1`), and the 12 s after each edit in which Revise sees it do not count. VS Code
  holds 65,307 of the 65,536 file watches of the machine. With no watch, a session runs the old code and still says that it applied
  the changes. The first run of today had this fault and does not count.
- **Both ways start with the package files on the disk.** The tree also has the recorded calls of one whole run, compiled in the base.

#### T5: the results (2026-12-17)

**The bar holds: the tree is better in each measure, in both runs.**

| Measure | Today, run 1 | Today, run 2 | Tree, run 1 | Tree, run 2 |
| --- | --- | --- | --- | --- |
| edit to last result, median of 30 | 116 s | 111 s | 23 s | 23 s |
| the longest | 277 s | 168 s | 54 s | 53 s |
| land run, three worktrees | 805, 1,054, 988 s | 656, 665, 640 s | 143, 130, 126 s | 101, 98, 93 s |
| Pss at rest, at the base | 7,521 MB | 10,008 MB | 3,054 MB | 3,480 MB |
| Pss at rest, after ten edits | 14,491 MB | 14,320 MB | 4,633 MB | 4,387 MB |
| peak of Pss in the ten edits | 17,599 MB | 16,074 MB | 9,981 MB | 8,298 MB |
| peak of Pss in the land runs | 14,514 MB | 14,970 MB | 10,008 MB | 10,653 MB |
| processor time of the ten edits | 4,632 s | 4,068 s | 1,724 s | 1,516 s |
| processor time of a land run, median | 2,251 s | 2,339 s | 316 s | 251 s |

- Revise applied 3 of the 10 edits. For the 7 others, the session loaded its packages again. For the 3, the median is 48 s today and
  26 s in the tree.
- In one edit (`dd2a10d2f`), two sessions of the second run took 41 and 43 s, and the tree took 45 to 49 s in its first run and 25 s in
  its second one.
- Each of the 60 requests gave the same counts in both ways. In the land runs, 386 to 389 of 390 parts did. The others:

| Part | What differs | Cause |
| --- | --- | --- |
| `test_build_editor`, each run | one check is skipped | the root has both test packages |
| `test_supervised_runs`, 5 of 6 runs | 3 checks fail today, 4 in the tree (3 in one run) | no file watches on this machine |
| `test_task_execution` one time, `test_task_group_verbs` two times, of 6 runs | a stop directly after the start of a program is lost, and the test waits 30 s | a race of the stop of a task in projectured. Code that is compiled already makes it more frequent |
| `test_kernel_frame_guards` one time of 6 | the ratio of two frame times is 42 and 52, and the bound is 3 | the check compares the shortest frame of a burst of 10,000 operations with that of a burst of 100. In this run, no frame of the large burst was short |

#### T5: the newest commits of `main` (2026-12-17)

The ten edits are easy ones, so I also asked for the newest commits of `main`, each one as a new base, with no recorded calls: the 21
commits of 10 to 17 December that change a source or a test. The time is that of the apply, the keep and the load. **This count found three faults, and all are repaired:**

- **A commit that stopped the trial with an error gave the status `failed`, and only a refused base gets a new root** (`78237f99f`). Each
  worktree of such a commit would go on without the tree. A stopped trial is a refusal now, and a base whose child failed two times for
  another reason gets a new root too (`14c77e7`).
- **Each evaluated `using` looked up each name of each expression of its module again** (`8888e95`). All test files of the platform are in
  one module, so one `using` took 2 s, and a changed `export` evaluates 18 of them. `c7f45848f` (10 files) took 51 s as the first edit of a
  root, and 17 s after the repair. The newest commit (97 files) did not end in 900 s before the repair.
- **A load of a file lost the numbers of the closure names** (`8263b57`). Julia names the type of a closure in the function `f` with the
  smallest number `N` that has no binding `f##N` in the module, and it makes that binding. A file carries the type and not the binding. So
  the next definition of `f` gave its closures the names of those of the file. This gave a **wrong result** in the new test: `f(1)` gave 10
  and not 12 after a new method of `f`. The apply of an edit sees the new meaning of such a name and evaluates the other definition again,
  so the apply was correct, but it looked through all methods one time for each name: 113 times for `test_task_views`, 33 s. After other
  files, `c7f45848f` took 103 to 111 s, and it takes 18 s now.

The last count, with all three repairs:

| | Commits | Time |
| --- | --- | --- |
| A file of changes carries it | 18 of 21 | median 36 s; 10 s or less for 7; 22 to 75 s for 7; 102, 162, 182 and 262 s for 4 |
| A new root | 3 of 21 (`d52268c98`, `78237f99f`, `fd5271c8c`) | 66, 222 and 141 s |
| No answer | none | |

Other sessions used the machine during this count (a load of 17 to 41 on 32 cores), and the same commit took up to 1.6 times as long as in a
quieter hour. So these times are upper values and no measure of the repairs. Three of the four slowest commits are wide: `2c01c3d70` has 198
Julia files, `b7de62806` 97 and `a4194d15b` 93. In one apply of `2c01c3d70`, the trial took 60 of 118 s, and 25 s of it was one step:
the compare of the 494 values that can change in place, 218 times. I did not change this step. It is the first candidate of a next plan.

#### T5: the time after a new root (2026-12-17)

A change of `src/` or of Julia makes a new root, and so did 3 of the 21 commits. All recorded calls (67,152) then compile again. The
runs above start with that code, so I ran the measure one more time with none of it. **The first try was far worse than today:** the
median from the edit to the last result was 431 s, against 111 s, and the run did not end in two hours. Two faults caused this, and
both are repaired (`b8164e5`):

- **A worktree kept the holder that started before its base had the code.** Each of its parts compiled what it called, at each request,
  and one client waited 1,247 s while the tree compiled all 66,000 calls in the holder of its worktree. Now a worktree gets a new fork of
  its base at its next request, when the base took a file after the last fork.
- **The base loaded each file only while no client worked.** So 12 minutes of compile became 1.5 hours. Now the base goes on beside the
  clients of its worktrees, because it has no client of its own.

The same measure after the repairs, with the final code of `b8164e5`:

| | Today, run 2 | New root, before | New root, after |
| --- | --- | --- | --- |
| first request of each worktree (ten parts) | 97 to 124 s | 400 to 414 s | 591 to 648 s |
| first edit | 112 to 168 s | 354 to 460 s | 90 s |
| the later edits | 41 to 140 s | 302 to 724 s | 12 to 54 s |
| median of all requests after an edit | 111 s | 431 s | 28 s |
| peak of Pss in the first requests | 10,008 MB | 15,656 MB | 19,958 MB |
| peak of Pss in the ten edits | 16,074 MB | 17,877 MB | 10,683 MB |

- **What stays worse than today: the first request after a new root.** It takes about 10 minutes, and it has the highest peak of all,
  because three worktrees and the base compile at the same time.
- With no client, the base took all calls in 15 minutes, with 8 processors at the most.
- The second edit waited 11 minutes for room on the machine, and the base compiled in this time. With no such wait, the second edit is
  slower than the table says.
- Each of the 30 requests and each of the 390 parts of the three land runs gave the counts of today, but for `test_build_editor`
  and `test_supervised_runs` of the table above.

**One more repair (`b629200`):** the stop of two clients during the load of the same new base counted as two failures of that base, and
it got a new root. The failure of a client that ended does not count now.

**The last run, with this final code and a base that has its calls, holds the bar in each measure:**

| Measure, three worktrees | Today, the better of two runs | Tree, final code |
| --- | --- | --- |
| edit to last result, median of 30 | 111 s | 26 s |
| the longest | 168 s | 58 s |
| land run | 640, 656, 665 s | 95, 96, 96 s |
| Pss at rest, at the base and after ten edits | 7,521 and 14,320 MB | 3,417 and 4,287 MB |
| peak of Pss in the ten edits | 16,074 MB | 10,497 MB |
| peak of Pss in the land runs | 14,514 MB | 10,349 MB |
| processor time of the ten edits | 4,068 s | 1,674 s |
| processor time of a land run, median | 2,251 s | 205 s |

All 30 requests gave the counts of today, and 388 of the 390 parts did in each land run. The two others are `test_build_editor` and
`test_supervised_runs`, as above.

## 5. The stop

The work stops and I report, with no repair that this plan does not name, when:

- a bar of a step does not hold;
- a result of the tree differs from that of a normal run, and the cause is in the kept code;
- a step needs a change of Julia other than that of P4;
- a fork of Julia can not enter a sandbox (T1, point 4).

## 6. Not in this plan

- The suites of the domains and of the applications, and the build of the omnet IDE.
- The packages that open a window or a database in a process that forks.
- The full proof that the kept code is correct. The comparisons of T1 and T3 and the CI are checks
  and no proof.
- The merge of the Julia branches into the default Julia, and a pull request to Julia.
- A change of the land rule in `CLAUDE.md` of projectured-julia. The owner decides about it after T5.
- A merge into `main` or a push. Each needs the word of the owner.
