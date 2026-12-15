# The record of a code names all that the compiler used

> **Status (2026-12-15): done. The owner approved it ("yes, implement the plan"). R3 missed its bar for
> the load time and the memory of one edit, and the owner accepted that: "yes, accept the cost and
> continue with T1". All commits are local.**
>
> The owner asked: "why don't we simply keep track in the compiler of what was used (which can
> change) when the code was compiled?", and then said "yes, write the plan for the complete record".

This plan belongs to step T1 of
[the tree of holders runs the tests](../pending/the-tree-of-holders-runs-the-tests-of-the-kernel-and-the-platform.md).
T1 stopped because the tree gave wrong results. When this plan is done, T1 continues.

## 1. The goal

After an edit, the tree keeps compiled code that is still correct. It decides that from what the
compiler used when it made the code. Today the record of these uses has gaps, and each gap gave a
wrong result. After this plan:

1. the record names each thing that the compiler used and that an edit can change;
2. the decision reads the record, and nothing else;
3. code that Julia ended for a reason that the record does not show is compiled again. So a gap that
   nobody knows costs time, and does not give a wrong result without a count that shows it.

Goals of the session, in the words of the owner: "correctness is important" (2026-12-13), and "we
need to beat the stock method in every measure" (2026-12-12).

## 2. The facts

Words: a **code instance** is one compiled version of a function for given argument types. An
**edge** is an entry in the list that Julia stores with a code instance, so that a later change can
end it. The **trace** is the second list, which the earlier plans added. To **end** code is to say
that no new call can use it.

### 2.1 The four faults

| | The edit | Why the tree kept old code |
| --- | --- | --- |
| Fault 1 | `const LIMIT = 5` becomes 7; `read_limit() = LIMIT` | No list names `LIMIT`. Julia finds this reader with a scan of the source of each method. |
| Fault 2 | A method moves to another file | The apply deletes the old method, then defines the new one. Julia notes which method is in the place of another only when the new one replaces a valid one. So a run at compile time still calls the old body. |
| Fault 3 | A second edit, on top of a first | Kept code names the first version of a function that it calls. Julia ends only the code that names exactly the version that ended. |
| Fault 4 | `using HolderLow: LIMIT as NAMED`, and `LIMIT` becomes 7 | The edge names `NAMED`. But the keep compares the import itself, which did not change, and not the value behind it. Found for this plan. |

### 2.2 What the record holds today

| What the compiler used | Where it is stored |
| --- | --- |
| the function that a call finds | edge |
| the summary of a called function: its result type, its effects, its constant result | edge: the version of the code that has the summary |
| a copied body, a value of a run at compile time, the output of a generator | trace |
| a global that stays in the code after the optimization | edge |
| a global whose value the compiler put into the code, or used for a type | **nowhere** |

### 2.3 More facts for the design

- **F1. Each read that an edit can change already passes one of two functions.** A read makes the
  range of worlds smaller in which the code is valid. Inference does this in `update_valid_age!`
  (35 calls), and the optimizer in `narrow_valid_worlds!` (2 calls). Stock Julia is wrong without
  this, so no read can leave it out.
- **F2. Julia has a definition of "the same global".** `binding_access_key` gives all that the
  compiler reads from a global, through imports too.
- **F3. The record grows by at most 1.9 MB for the system image** of 178 MB. It has 81,245 code
  instances. The sources of their methods name 386,243 globals that can change, counted for each
  code instance, and 140,517 edges name a global now. An entry has 8 bytes. The count takes
  branches that inference never reached too. The entries for the loader of an image are not in it.
- **F4. In a new process, valid code names only valid code.** Of 80,968 valid code instances, 0 name
  an ended one. The keep breaks this rule, and that is fault 3.
- **F5. The edges of a code instance can be replaced.** The field is atomic and not constant. A
  store into a code instance of an image worked.
- **F6. The child and the holder both delete first and define then.** `rc_delete_removals!` runs
  before the evaluation, and `changes_install!` deletes the methods of the list `DELETED` first.

## 3. The design

### 3.1 One check

Each entry of the record is a question that the compiler asked. Its answer is in the program:

| The question | The answer is the same when |
| --- | --- |
| what is this global? | `binding_access_key` gives the same before and after the edit |
| which function does this call find? | no added method matches the call, and none that it found is gone |
| what is the summary of this function? | the new code has an equal summary |
| what is the body of this function? | the function needs no new code |
| what did this run at compile time give? | nothing that the run can reach changed |
| what did this generator give? | a new run gives an equal body |

After an edit, the keep takes each code instance that Julia ended and asks its questions again:

- a question has another answer: compile the code again;
- **no question of the record can have another answer: compile the code again, and count it as
  `keep_unexplained`.** Julia had a reason to end the code, and the record does not show it;
- else: keep the code.

### 3.2 The decisions of this plan

Each one is a proposal that the approval of the plan approves.

- **C1. Inference records each global that it reads,** where it makes the range of worlds smaller for
  that global (F1). The entries go into the trace, in a new list `globals`, and not into the edges.
  Julia asks each edge again at each load of a package, and it does not need these.
- **C2. The record holds the question. The program holds the answer.** The program of before the edit
  still has the old value of a global and the old summary. So no answer is copied into the record.
  This works only when the record of each valid code fits the program of now, which is C4.
- **C3. A global is changed when its access key is changed,** also through an import. This closes
  fault 4. The child computes the list, because only its process has both states, and writes it into
  the file, as today.
- **C4. After each load, the holder makes the record of kept code current.** Each entry that names an
  ended version, or a method that was replaced, gets the valid one in its place. The test of the
  summaries proved that the answers are equal, so the new entry is true. F4 then holds in each
  holder, and Julia's own walk finds the code at the next edit. This closes fault 3.
- **C5. The one who deletes a method and defines another in its place tells Julia.** A new function
  of the runtime, `jl_note_method_in_place(old, new)`, adds the pair to the table that exists. The
  keep calls it before it makes code valid, in the child and in the holder. This closes fault 2.
- **C6. Code that the keep does not need any more leaves `src/keep.jl`:** the search for the instance
  that stands for a method of an earlier edit (`find_changed_instance`), and the second loop of
  `keep!`. Both exist only because the record names old versions.
- **C7. The rules for the recursion groups, the exceptions and the callees without a code instance
  stay.** They close places where the compiler read a result that it did not store. The study
  counted them: each takes away 21 code instances or fewer of 48,915.

### 3.3 How we know that the record is complete

No proof exists. Three checks look for a gap, and each one looks in another way:

1. **The worlds explain the record.** For a code instance, the ranges of worlds of all its entries
   together must give its own range. A read with no entry shows as a range that is too small (F1).
   The test asks this for each code instance of a program that is loaded from sources, where each
   definition has a world of its own.
2. **The count `keep_unexplained` is 0** in each test of this plan.
3. **Chains of edits** give the results of a new process (step R2).

A code instance that ended for two reasons, of which the record shows one, passes check 2. Checks 1
and 3 are for this case.

## 4. The steps

The work is on the branch `tests-in-the-tree` of CompilerServer.jl, and on a new local branch
`complete-record` of Julia, on top of `definition-places`, in the same tree
`workspace/julia-definition-places`. Each Julia run is a job of `bounded-run`.

### R1 The record in Julia

1. Inference records the globals (C1).
2. The runtime gets `jl_note_method_in_place` (C5).
3. `test/worlds.jl` gets a test of C5: delete, define, then call through code that a tool kept valid.
4. The tests of the compiler get check 1 of section 3.3, on a module with each kind of read: a global
   by `using`, by name and through its module, a typed global, a store, a constant in a copied body,
   a generator, a call that finds several methods.
5. Run the Julia tests `worlds`, `precompile`, `Compiler`, `atomics` and `cmdlineargs`, and those of
   `JuliaLowering`, and compare with `image-levels`. The tests of `definition-places` did not run yet,
   so this run is for both commits.
6. Build the packages that the two test packages of projectured-julia load, with `image-levels` and
   with this branch. Compare the size of the package files, the time of the build and the time of the
   load.

**Done (2026-12-15),** in the commit `20982d1bc3` of Julia. Facts and decisions:

- The trace leaves out a global that the edges name, and a constant of `Core` that no program can
  change. `record_global_read!` makes the range of worlds smaller and adds the entry in one step, at
  each of the 7 places where inference reads a global.
- **Check 1 found a called function with no entry,** in a recursion. A recursive call can widen the
  signature of the callee. The compiler then uses the facts of the wide version, but the edge named the
  narrow one, which never gets code. So Julia itself left old code valid after an edit. A test of
  `Compiler/test/invalidation.jl` shows it on four small functions: 2 of their code instances stayed
  valid. The repair: at the end of a recursion group, such a caller gets an edge to the code whose facts
  it used (`link_cycle_ci_edges!`). The entry is an edge and not a part of the trace, because Julia must
  end the caller.
- Check 1 runs in the tests on 20 kinds of reads. Without the list `globals`, 3 of them fail. It also ran
  on a program of 12 packages of the standard library, loaded from sources, with 2,168 new code
  instances: 50 had an unexplained range before the repair, and 4 after it. Each of the 4 is a lookup
  whose result the code does not use: two finalizers that the compiler did not copy, one earlier visit
  of a statement with a narrower type, and one inference for the signature that Julia compiles. They are
  no missing entries.
- The Julia tests `worlds`, `precompile`, `Compiler`, `atomics`, `cmdlineargs`, `JuliaLowering`,
  `staged`, `core` and `loading`: one failure, which `image-levels` has too (`cmdlineargs`, line 1970:
  `--bug-report=rr-local`). `precompile` has 830 passes in place of 836: one test set makes a check for
  each compiled file of `Test` in the tree, and the older tree holds more of them. The analysis of
  `src/gf.c` (`make -C src analyze-gf`) finds nothing.
- Point 6, the size: the 11 packages that compile for the two test packages of projectured-julia have
  174.2 MB in place of 173.0 MB with no recorded calls (0.7 % more), and 510.3 MB in place of 496.4 MB
  with them (2.8 % more).
- Point 6, the time. Other programs run on the machine, so two builds with the same Julia differ by up
  to 30 %. The steady measure is one thread on the core that the kernel keeps for measures, with the two
  Julias in turn, for `image-levels` and for this branch. With recorded calls, ProjecturedPlatform
  builds in 224.8 and 225.7 s against 226.5 and 227.9 s (0.9 % more), and ProjecturedJSON in 16.34 s
  against 16.42 s on average of 6 builds (0.5 % more). The load of the two test packages, the best of
  12: 1.35 s against 1.29 s with no recorded calls, and 2.53 s against 2.55 s with them.

**The bar holds:** no test fails that passes with `image-levels`. Check 1 finds no code instance with a
missing entry. The files are at most 3 % larger, and the build and the load take at most 3 % more
time.

### R2 The keep reads the record

1. C3, C4, C5 and C6 in `src/`, and the rule of `keep_unexplained`.
2. After each load, the test asks F4 for the whole program of the holder: the count of valid code
   that names ended code, or a method that was replaced, must be 0.
3. `test/holder.jl` gets more edits: the constant of fault 4, the same constant through its module and
   in a copied body, and a typed global that gets another type. The loop of definitions moves to a
   file of its own, so that a refusal of it stops no other edit.
4. `test/holder.jl` runs each edit alone, each ordered pair of edits, and 100 chains of 8 edits in a
   random order with a fixed start value. After each edit, the results and the digest of the program
   must be those of a new process.
5. `test/runtests.jl` runs `test/holder.jl` when the Julia has the functions that it needs. Run it
   with the default Julia and with the new one.

**Done (2026-12-15).** Facts and decisions:

- The compare of C3 looks at each global of each loaded module: 16 ms on the 119,868 globals of the
  program of the two test packages of projectured-julia. It answers `:same`, `:equal` (the change gave
  the global a new partition that means the same) or `:changed`. An equal global explains why code ended
  and puts nothing into the list. The file holds the answer of the child (`SET`).
- **The new test found a fault of the keep.** Julia ends the code of the callers of a replaced method, and
  not the code of the method itself. So the keep took the old code of a replaced method for valid, and
  did not compare its result type: an edit of a result from `Int` to `Float64` gave a wrong number. Now an
  entry is valid only when its code did not end and dispatch finds its method (`is_valid_code`). The keep
  and the check F4 use this one function.
- **The new test found a fault of the load of a file of changes.** Julia lists each method that reads a
  global of its own module in that module, and it marks the method. The mark was in the file, and the
  list was not. So a later change of the global did not end the code of a method that came from a file.
  Now the load takes the mark away, and the stock check lists the method (`changes_unmark_methods!`). This
  is no gap of the record: the edge names the global. It is a list of Julia that a file did not carry.
  The repair needs no change of Julia.
- A process that waited for the lock of a package file has a watch of a file, and Julia refuses its fork.
  The first holder of three of four trees ended in this way. The trees of the test have a depot of their
  own. A root of T2 and T3 must not wait for a lock: its packages must be compiled before it starts. The
  holder now writes the end of each holder below it into its log, with the exit code.
- The methods of the loop went to a file of the other package: a new export of the low package evaluates
  each loop of its module again, and the child refuses that.
- The test has 14 edits. The child takes 12 of them, and refuses the methods of a loop and the new type of
  a typed global. The chains and the pairs use the 12. A run in which one part of the keep is switched
  off fails, for each of four parts: the current records (C4), the compare through imports (C3), the new
  `is_valid_code`, and the repair of the load. Without the compare through imports the results stay
  right, and `keep_unexplained` shows the gap.

| run of `test/holder.jl` | edits | taken | differences | `keep_unexplained` | stale entries |
| --- | --- | --- | --- | --- | --- |
| each edit alone | 14 | 12 | 0 | 0 | 0 |
| all ordered pairs | 144 | 144 | 0 | 0 | 0 |
| 100 chains of 8, start value 1 | 800 | 800 | 0 | 0 | 0 |
| 100 chains of 8, start value 2 | 800 | 800 | 0 | 0 | 0 |

The full run takes 5 minutes with 8 trees. `test/runtests.jl` runs the edits alone, the pairs of 2 edits
and 4 chains, in 1 minute 20 s. The suite of CompilerServer passes with the new Julia and with the
default one, which can not fork and does not run this test.

**The bar holds:** no difference in any chain. `keep_unexplained` and the count of point 2 are 0. A refused
edit is no fault here, but at least three quarters of the edits must be taken, or the chains test too
little.

### R3 The measure on projectured

1. A root with the packages of the two test packages. Apply the edits B1, B2, W1 and W2 of the study, each
   alone, and then the four in a row in one holder.
2. Do it two times: with the keep of today (`0b898ec`) and with the keep of R2.
3. Run the 10 parts of the platform sample after each edit.

**The bar:** each part passes. `keep_unexplained` is 0. For each edit alone, the list of code to
compile has at most 5 % more members than with the keep of today, the load of the file takes at most
10 % more time, and the holder has at most 10 MB more memory alone.

Then T1 of the other plan continues, with its points 3 to 6. The refusal of a second edit of the
same function belongs to its point 3.

#### R3: the result (2026-12-15)

**The bar does not hold, and the owner accepted the cost.** The load of the file takes more time than the
bar allows for W1, B2 and W2, and the holder has more memory alone than the bar allows after B2. The
other parts of the bar hold.

Three runs of each version, in turn, with no other job of this task. "Before" is the keep of `0b898ec`,
"after" is `0c33333`. Each number is the median of the three runs, after the edit alone:

| Edit | Code to compile, before and after | Load of the file, before and after | Memory of the holder alone, before and after |
| --- | --- | --- | --- |
| B1 | 176, 176 | 137, 147 ms (+7.3 %) | 81.4, 82.1 MB (+0.7) |
| W1 | 270, 270 | 122, 139 ms (**+13.9 %**) | 69.8, 70.4 MB (+0.6) |
| B2 | 2,820, 2,820 | 492, 564 ms (**+14.6 %**) | 218.9, 239.0 MB (**+20.2**) |
| W2 | 1,004, 1,008 (+0.4 %) | 1,178, 1,354 ms (**+14.9 %**) | 289.8, 269.5 MB (-20.3) |

- In each run, each of the 10 parts passes after each edit, alone and in a row. `keep_unexplained` is 0 in
  the child and in the holder. No valid code names ended code.
- Single runs differ by up to 26 % (B1, after). But for W1, B2 and W2 the slowest of the three runs
  before is faster than the fastest run after, so the difference is no noise.
- With the four edits in a row in one holder, the load takes 2, 24, 25 and 26 % more time (B1, B2, W1, W2),
  which is 3, 111, 24 and 295 ms.
- **Where the time is.** The holder walks the record of each kept code two more times: to ask why the code
  ended (the rule of `keep_unexplained`), and to put the valid entries into the record (C4). And the test
  of the summaries now looks at each entry for its method too (`is_valid_code`). For B2 these take about
  17, 34 and 24 ms more, and for W2 about 61, 97 and 48 ms. The load then saves 8 and 53 ms in the step
  that makes the kept code valid.
- **The cause of the 20 MB of B2 is not known.** The holder writes 5,134 new lists of edges after B2. But
  it writes 8,348 after W2, and there it has less memory than before.
- **The part of one edit.** From the request to the loaded file, B2 takes 28.8 s and W2 177 s, most of it in
  the apply of the child. The added load time is 0.07 and 0.18 s of that.

**The measure needed one more thing.** With the apply of R2, the child of W2 needed more than 28 GB and did
not end. So the root now records what each top-level expression used (`0c33333`), in 20 s one time, and a
child evaluates only the expressions that the edit touched. Both versions of the measure have this
commit. It belongs to point 3 of T1.

**A possible repair, which this plan does not name.** The three walks can be one walk. No measure shows
yet whether that is enough for the bar.

## 5. The stop

The work stops and I report, with no repair that this plan does not name, when:

- a bar does not hold;
- check 1, or a chain of R2, shows a read that fits no row of the table in section 3.1;
- a step needs a change of Julia other than C1 and C5.

A check that shows a global or a called function with no entry is no reason to stop: C1 names the
repair.

## 6. Not in this plan

- A proof that the kept code is correct. The checks of section 3.3 look for gaps.
- A run at compile time that reaches code which no entry names, in a function whose author declares
  its effects. Stock Julia has the same gap.
- The change of the edges of Julia itself, or of its scan of the sources. Both stay for stock use.
- The refusals of the apply. They cost time and give no wrong result, and T1 has them.
- A merge into `main`, a push, or a change of the default Julia. Each needs the word of the owner.
