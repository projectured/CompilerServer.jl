# A change stops at an equal summary in the tree of holders

> **Status (2026-12-13): done. Each step is done.** With the stop, the last result of the large
> change comes 18.1 to 18.2 s after the edit, against 35.4 to 35.5 s. The check of S5 finds kept
> method instances with a different source: 1 in B2 and 6 to 12 in W2. No difference is a read of
> the change: the stock compiler gives another source when the code of a callee comes from the
> same inference run than when it comes from the cache. The owner took the check as passed on
> this reading, and said that we return to the question of correctness: the proof that the kept
> code is correct is open. The first time, S3 and S4 stopped by section 6.
> Then the owner said "yes" to the question "Do I change the compiler on the local branch
> read-trace, so that the file of a child also keeps the inferred code of each member that has a
> kept caller, and then run S3 to S6 again?". The step S4a holds that change. The owner said
> "yes, implement the plan" on 2026-12-13. Before that, the owner said "yes" to the question
> "Do I write that plan, for the stop of a change in the tree of holders with a measure on the
> platform sample, into the plan folder of CompilerServer.jl?". Then the owner said "yes" to the
> question "Do I change the plan so that the compiler writes the mark, on a new local branch of
> the Julia fork, and keep the other parts of the plan as they are?". The decisions of section 3
> are proposals of the assistant.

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
  - The rule of that count finds again, in the stored data, a fact that the compiler had when it
    made the code. The rule is safe only when it knows each way in which the compiler uses a
    callee. So in this plan the compiler writes the fact.
- **This plan puts the parts together** in the compiler child and in the holder of the study,
  and measures the time and the memory on the platform sample.
- **The base** is the result of `plan/done/the-tree-of-holders-needs-less-time-and-memory.md`
  with its five improvements. Section 5 has its numbers and the numbers of the stock way.
- **One change of Julia, and no change of a product.** The compiler writes how each caller used
  each callee (decision 1). The change is Julia code in `Compiler/src`, on a new local branch of
  the Julia fork, in a worktree of its own. The branch starts at `fork-threads`. The trees
  `julia-fork-threads` and `julia-compiler-server-1.14` do not change, and the new branch is not
  pushed. The other code is in `documentation/study/one-server/holder-tree/`, on the branch
  `one-server`. The folders of the sample are those of `/var/tmp/h8`.
- **The list of the steps is fixed.** A new step needs the word of the owner.
- **The owner judges the result.** This plan promises no number.

## 2. The words

- The **summary** of a code instance: its result type, the type of its exception, its constant
  result, its effects, and the escape facts of its arguments.
- A **read**: what the compiler took from a callee when it made the code of a caller. There are
  three kinds. The compiler read only the summary. Or the caller holds a **copy** of the body of
  the callee. Or the caller holds a **value**: the result of a run of the callee at compile time.
- The **trace** of a code instance: its callees with a copy, and its callees with a value. The
  compiler writes it. It is the mark of the question to the owner. This plan uses the word "mark"
  only for a call that a child marks for the compiler.
- The **cone** of a change: each code instance that the change ended.
- The **list**: the method instances of the cone that need new code.
- A method instance of the cone that is not in the list is **kept**: its code becomes valid
  again, and it is not compiled.

## 3. The decisions

Each decision is proposed by the assistant.

1. **The compiler writes the trace.** When the compiler publishes a code instance, it stores the
   trace with it. It adds an entry at each place where it takes more than the summary:
   - **A copy:** the inline step takes the source of the callee (`resolve_todo`, and the inline
     of a finalizer). The modify operation is a copy too, because the code generator copies its
     function.
   - **A value:** the compiler runs the callee with constant arguments (`_concrete_eval_call`,
     and `concrete_eval_invoke` in the interpreter of the optimizer).
   - **Work with no code instance of its own:** the compiler infers the callee again with
     constant arguments, or interprets its body. The caller gets a copy of that callee, and each
     entry of that work. A local proof (`LocalInferenceProof`) carries the callees of that work
     to the caller today, and it carries the entries in the same way.
   - **Reused code:** when codegen needs the source of a code instance that has none, the
     compiler infers it again. If an equivalent code instance is in the cache, the compiler
     compiles the second source into it (`compile!` of an image, `add_codeinsts_to_jit!` of the
     JIT). That code instance then takes the reads of the second trace. If the second source has
     no trace, the code instance loses its trace. *Found in S2*, by the check of the debug
     information.

   The trace is stored beside the escape facts, in `analysis_results`. The step that makes the
   list of the callees flat (`materialize_inference_edges`) builds it. So the stored list `edges`
   and each reader of it stay as they are. If a local proof can not carry the entries, each
   callee of the proof counts as a value. That is safe, and the facts of S3 show its cost.
   *Rejected:* an entry in `edges`. A reader of `edges` takes an entry that it does not know as
   the signature of an `invoke`. *Rejected:* the rule over the stored data of the first probe. It
   finds again a fact that the compiler had, and it is safe only when it knows each way in which
   the compiler uses a callee.
2. **The list comes from the trace.** A method instance of the cone is in the list when its ended
   code:
   - is of a changed method, or
   - has callees and no trace, or
   - holds a value of a callee that is in the cone or is of a changed method, or
   - holds a copy of code of a member of the list.

   *Found in S3 after S4a:* a change can be more than a new body, and the stop must not keep code
   that such a change ended. So a method instance of the cone is also in the list when:
   - its method has no method in its place, or
   - its ended code names a binding that the change set, or
   - one of its calls can find a method that the change added, or names a method that has no
     method in its place, or
   - its ended code is in no image. A holder made that code in memory. The writer copies it into
     the file of a child, and the stock check of a holder refuses the copy, because the copy
     names ended code of a member. The body of such code did not change, so it joins the list
     after the rule of the copy: a caller with a copy of it is not in the list for that copy.

   The other code of the cone read only summaries. It is kept when decision 7 holds.
3. **The child and the holder each compute the list, with one function.** The trace is in the
   code instances of the package files and of the files of changes, so each process has it. No
   new data goes from the child to the holder. *Rejected:* a list in the file of changes. It is a
   new payload, and an address of the child is not valid in a process that loads a stored file.
4. **A compiler child ends the cone as today, and then makes the kept code valid again.** The
   stock walk runs at each definition of the apply. After the apply, the child computes the list,
   writes the open last world into each kept code instance, and puts it back in the lists of the
   callers of its callees. This comes before the inference, so the inference of a member of the
   list finds its kept callees valid.
5. **A holder does the same between the install and the check of the new code.** The install of
   a file of changes ends the cone in the holder. The stock check of the new code of the file
   comes after it. The holder of the study runs these steps itself, as
   `changes_install_restored!` does, with the keep step between them. *Rejected:* an install
   with no walk. It needs a second change of Julia, in the C code of the walk.
6. **A jump at each old entry.** For each member of the list with old machine code, and for each
   method instance of a changed method with old machine code, the holder writes a jump to the new
   machine code of the file. It writes through `/proc/self/mem`. A caller that read only the
   summary of a changed method is kept, so it arrives in the new code through this jump.
7. **A test of the summary, with a safe way back.** A member of the list keeps its callers only
   when its new code has an equal summary, the same form of the call, and machine code. If not,
   its callers, and their callers, are not kept: they stay ended and get new code as today. The
   trace is not a part of the summary: the test compares the escape facts of `analysis_results`,
   and not the trace.
8. **What a child compiles.** The recorded calls of the parts that have no valid code after the
   keep step, as the rule of H7 says, and each member of the list with old machine code. A kept
   caller can call that old machine code, so the new code must be in the file.
9. **The reached parts stay those of today.** A part is reached when the change ended the code
   of one of its recorded calls, before the keep step. A kept call can arrive in changed code
   through a jump, so the part must run.
10. **A task of an old world gets the new code.** A jump is valid for each world. This follows
    the statement of the owner "one version of a function in a process". No code of the project
    runs in a holder at a load, and a part is a fork that starts after it.

## 4. The steps

Each run is the run of the improvements plan (`drive.py server` with
`config-platform-folders.json`, the store, only the reached parts, the level 1 of optimization,
each core, the parts at one time), in one job of `bounded-run`. An option `--stop` of
`holder_tree.jl` turns the stop on. The runs of S1 use the Julia of `fork-threads`. Each later
run uses the Julia of the new branch.

### S1 The base runs — done (2026-12-13)

1. One run with an empty store, and one run with the full store, with no stop.
2. **The check:** the numbers repeat those of section 5.

**Result.** The runs `stop-s1a` (empty store `/var/tmp/h8/store-base`) and `stop-s1b` (that
store full, 352 MB) are in `record/equal-summary/` of the study. They repeat the base:

| The measure | `stop-s1a` | `stop-s1b` |
| --- | --- | --- |
| The edit to the last result, W0 / W1 / W2 | 1.9 / 18.1 / 35.1 s | 1.9 / 17.5 / 34.3 s |
| The three worktrees are ready | 83.3 s | 12.7 s |
| The peak of the sum of Pss, setup / after the edit | 7,501 / 5,839 MB | 2,868 / 5,990 MB |
| The sum of Pss at rest | 911 MB | 744 MB |
| The processor time, setup / after the edit | 376 / 200 s | 23 / 198 s |

The compiler child of W2 needs 28.1 to 28.9 s, and writes 49,754 code instances.

### S2 The compiler writes the trace — done (2026-12-13)

1. ~~Make the branch `read-trace` of the Julia fork from `fork-threads`, in the worktree
   `/home/projectured/workspace/julia-read-trace`.~~ Done, with a copy of the built tree, as
   `julia-fork-threads` was made.
2. ~~Change `Compiler/src` as decision 1 says: the type of the trace, an entry at each place, and
   the store of the trace with the code instance.~~ Done: commit `b3e9d391a0` on `read-trace`.
3. ~~Make one build of Julia in the worktree, in one job of `bounded-run`. The tests of the
   compiler pass as they do on `fork-threads`.~~ Done. A build needs 5 min. The tests of the
   compiler (`test/runtests.jl Compiler`, 3 min) give 558,057 pass, 50 broken and 0 fail. The 50
   broken checks are the markers of `fork-threads`. Four checks of the internal edge stream
   expected no read, and now expect the read of a concrete result. A new test covers the reads of
   reused code (commit `b6021b5517`).
4. ~~Write a small package that shows each kind of read, as the package of the jump probe does:~~
   Done: `documentation/study/one-server/equal-summary/trace/` (`TraceProbe`, `trace_probe.jl`).

   | The callee in `price` | What the compiler does | The trace of `price` |
   | --- | --- | --- |
   | `rate`, with `@noinline` | It keeps the call | No entry |
   | `scale`, a small function | The inline step copies it | A copy of `scale` |
   | `table(6)`, which can run at compile time | It runs the callee | A value of `table` |
   | `pick(true, x)`, inferred again with `true` | Work with no code instance | A copy of `pick`, and the entries of that work |

5. ~~Make one new set of package files for the sample with the new Julia. The files of the base
   stay.~~ Done: Julia compiles the 12 packages of the sample in 26 s. The 9 packages with a base
   file of the same kind have 146,027,300 bytes of `.ji` files in the base, and 146,492,516 bytes
   with the trace (+0.32 %).
6. ~~Do two runs with the new Julia and no stop: one with an empty store of its own, and one with
   that store full. They give the cost of the trace.~~ Done: `stop-s2a` and `stop-s2b`, with the
   store `/var/tmp/h8/store-trace`.
7. ~~**The check:**~~ Done.
   - The trace of each caller of the small package has the entries of the table.
   - The trace stays after a load of a package file, and after a load of a file of changes.
   - Each code instance of the package files with a stored list of callees has a trace.
   - For each caller in the package files, each method that its debug information shows as a
     copy is a callee with a copy or with a value in its trace.

   *The checks of the traces (`check_trace.jl`, `cycle_probe.jl`):* the probe of the small package
   passes each line of the table. The image and the package files of the sample have 98,250 code
   instances with a trace, 63,244 of them with a read, and 0 with a list of callees and no trace.
   The traces name 463,204 copies and 65,043 values. The debug information shows 217,483 inlined
   bodies at its first level, and the trace names each of them.

   The first build failed this check for 9 bodies, each in a cycle of calls: for example,
   `==(::WeakRef, ::Module)` inlined `isequal(::Any, ::Module)`, and `isequal` calls `==` again.
   The build of the system image infers such code again to get a source for codegen, and
   compiles that second source into the first code instance (the reused code of decision 1).
   The machine code then held a copy that the trace did not name, so the stop would keep a caller
   with old code. With the fix, the traces name 109,637 more copies and 13,592 more values, and
   the miss count is 0.

   *The runs:* each holder finds a trace on each code instance of each file of changes that it
   loads (R 153,962, B1 8,234, B2 22,786, W0 1,099, W1 9,626, W2 49,754 or 49,755). The trace
   costs no time and no memory that these runs can show:

   | The measure | `stop-s1a` | `stop-s2a` | `stop-s1b` | `stop-s2b` |
   | --- | --- | --- | --- | --- |
   | The edit to the last result, W0 / W1 / W2 | 1.9 / 18.1 / 35.1 s | 1.9 / 17.6 / 35.4 s | 1.9 / 17.5 / 34.3 s | 1.9 / 17.4 / 35.5 s |
   | The three worktrees are ready | 83.3 s | 86.8 s | 12.7 s | 12.5 s |
   | The peak of the sum of Pss, setup / after the edit | 7,501 / 5,839 MB | 7,534 / 5,613 MB | 2,868 / 5,990 MB | 3,308 / 5,889 MB |
   | The sum of Pss at rest | 911 MB | 810 MB | 744 MB | 973 MB |
   | The processor time, setup / after the edit | 376 / 200 s | 380 / 199 s | 23 / 198 s | 23 / 195 s |
   | The store | 352 MB | 375 MB | 352 MB | 375 MB |

   The sums of Pss at rest change by about 200 MB from run to run in both directions, so these
   runs do not show a cost of the trace in memory.
   - The size of the package files, the time of the first setup, and the numbers of section 5,
     each against the base of S1.

### S3 The stop in a compiler child — done (2026-12-13) after S4a, see the two results of S3 and S4

1. A function makes the list from the cone and its traces, as decision 2 says.
2. With `--stop`, a child makes the list after its apply, keeps the other code of the cone
   (decision 4), marks what decision 8 names, infers, tests the summaries (decision 7), and
   writes the file.
3. The child writes its facts: the size of the cone, of the list and of the kept code, the
   members of the list for each reason of decision 2, the members that the test of the summary
   did not pass, the marks, the code instances of the file, and its times.
4. **The check:** the facts of the children of B1, B2, W1 and W2. The file of each has only the
   code of the list and what the recorded calls need. No part runs in this step.

### S4 The stop in a holder — done (2026-12-13) after S4a, see the two results of S3 and S4

1. With `--stop`, a holder takes the world before the load, loads the file, installs it, makes
   the list, keeps the other code of the cone, runs the stock check of the new code, and writes
   the jumps (decisions 5 and 6). Where decision 7 does not hold, it ends the callers again.
2. The holder writes its facts: the list, the kept code, the jumps, the pages that the jumps
   made private, the members with no new machine code, and the valid code of the file.
3. **The check:** the list of each holder has the size of the list of its child. Each new code
   instance of the file is valid after the load. No member of the list is without new machine
   code.

### The result of S3 and S4, before S4a

The children keep most of the cone, and a child with the stop is faster. But a holder can not
test most members of the list, because their new code is not in the file. Then the holder ends
the kept callers again, and the parts compile them at run time. This is the case of section 6
"the test of the summary fails for many members", so the work stops here.

**The run `stop-s3f`** (the stop as the plan says it, with the corrections below):

| | B1 | B2 | W1 | W2 |
| --- | --- | --- | --- | --- |
| The cone (method instances) | 7,010 | 16,683 | 2,800 | 32,396 |
| The list: of a changed method / a copy / a value | 6 / 0 / 0 | 517 / 2,090 / 4 | 66 / 36 / 0 | 482 / 7 / 0 |
| Kept in the child | 7,010 | 14,589 | 2,764 | 32,389 |
| Members with a kept caller, tested | 6 | 2,094 | 69 | 373 |
| The test fails in the child | 1 | 7 | 0 | 9 |
| The test fails in the holder | 4 | 1,986 | 68 | 169 |
| Ended again in the holder | 6,378 | 14,478 | 2,762 | 5,901 |
| The compiler child, with the stop (`stop-s2a` with no stop) | 2.1 s (11.4 s) | 12.0 s (21.8 s) | 11.2 s (11.8 s) | 22.3 s (29.0 s) |
| Marks of the child (no stop) | 194 (1,642) | 3,562 (3,300) | 1,551 (1,728) | 2,615 (6,687) |

No member has no trace, so the trace of S2 gives each list. The holder computes the list of its
child each time (decision 3). The parts of the worktrees need 13.3 s before and 8.2 s after the
change in W1, and 47.9 s and 27.5 s in W2, against about 5.8 s in the base: they compile the
callers that the holder ended again.

**The cause.** In the holder, 1,979 of the 1,986 failed tests of B2 have no new code
(`no_new`). An image stores in the cache of a method instance only the code instances that its
exit compiled, and the code instances that a compiled code instance names in its `edges`
(`typeinf_ext_toplevel` in `Compiler/src/typeinfer.jl`, then `jl_rewrite_mi_caches` in
`src/staticdata.c`). The exit compiles a marked method instance whose signature is not
compileable as another method instance (`process_method_instance_for_compilation`). Most members
with a kept caller are such instances: inference made them for a call with exact types, for a
method that does not specialize on these arguments. Their new code exists in the child, but the
child does not compile it, and no compiled code names it, because the callers are kept. So the
file does not carry it. A push of the code instance into the list of new code, as
`changes_write!` does for its selection, does not change this (run `stop-s3f`).

**The safe rule (run `stop-s3g`).** The child fails the test of a member whose signature is not
compileable (reason `not_in_file`), so the child and the holder agree. Each part then passes (46
parts, result `done`, 0 fail, 0 error). But the child ends most of the kept code again: W2 ends
48,276 of 48,579 kept method instances again, and its child needs 32.9 s against 29.0 s with no
stop. So the stop gives no gain with this rule.

**What Julia must change** (section 6). The file must carry the new code instance of each member
that has a kept caller, also when the exit does not compile it. The place is the list `cis` of
`typeinf_ext_toplevel`: it gets the code instances that the child pushed with the tag of
`changes_write!`. Then the holder finds the new summary of each member and tests it as the child
does. The other way, the decisions of the child as data in the file, is the new payload that
decision 3 rejected.

**Facts found and corrections made in `stop.jl`:**

1. The child marks a member as its method instance (`precompile(mi)`). A mark by its signature
   faults in `egal_normalize_hint_types` of the runtime when the signature has free type
   parameters (run `stop-s3a`, children of W1 and W2).
2. A member can have more than one ended code instance, for example one that the apply made in a
   world between two definitions. A kept caller can have read the summary of each, so the test
   compares the new code with each of them.
3. A method instance of the cone that has valid code now stays in the cone for the rule of the
   list, because a caller can hold a copy of its ended code. The stop does not keep it. No run
   had such an instance.
4. A failed test ends the kept callers through `jl_invalidate_code_instance`. Its walk follows the
   backedges that `keep!` stored again, so it also ends new code that depends on a kept caller:
   code of a record call that the child inferred, or code of the file in the holder.
5. The test also fails when two ended code instances have equal constant results that are two
   objects (`===`): 7 members in B2, 9 to 111 in W2. The test stays strict.
6. The reached parts of a worktree change when its holder ends code again: a call with no code
   before the change does not count. With no failed test in the holder, they are those of the
   base.

### S4a The file keeps the inferred code of a requested instance — done (2026-12-13, the owner's yes)

The owner asked whether the files grow much, and whether a result file of the child is enough.
Then the owner said "yes" to the change of the compiler.

**The size.** The package files of the platform hold 666 code instances with no machine code
for the methods of the Projectured packages. Their objects take 896 bytes each as a mean and 500
bytes as a median (a process that loaded `ProjecturedPlatform` with the Julia of `read-trace`;
the tables of the image are not in this number). So the members of run `stop-s3f` add about
5 kB to the file of B1, 1.8 MB to the file of B2 (2,094 members; its `.ji` has 33.8 MB), 60 kB
to W1 and 0.3 MB to W2.

**Rejected: a file with the results of the test.** It repairs the test of this change, but the
next change is then not safe. A kept caller K reads the summary of a member M, and M calls a
function C. When C changes later, the walk of Julia ends K through the new code of M: from C to
the new code instance of M, and from M to K. A holder that has only the result of the test has
no new code instance of M, so the walk does not reach K. The holder needs the new code instance
of M with its `edges`. A file of our own must then name method instances and code instances of
another process, which is the work of the image writer.

**Rejected: the holder infers each such member again.** No file grows, but each holder pays at
each install and at each setup from the store, and it computes again what the child knew.
**Rejected: the direct callers of such a member get new code.** The child compiles more, and
the files grow by machine code.

1. The change, in `Compiler/src` of the branch `read-trace`: a request `precompile(mi)` for a
   method instance that the image compiles as another instance keeps the inferred code of the
   requested instance in the image. `compile_and_emit_native` finds these instances, gets
   their code instance from the cache of inference, puts it into the list of the caches of
   the image, and into the list of the code that the image stores with no compile.
2. One build of Julia. The tests of the compiler. A check with the probe of the trace: the
   image of the probe package has the inferred code of a requested instance whose signature is
   not compileable, and a process that loads the image finds it valid.
3. The package files again, and their size against those of S2. One run with no stop repeats
   the numbers of S2.
4. S3 and S4 run again, with no reason `not_in_file` in the child.

**The result of S4a.**

- The change is the commit `7affc5401f` of the branch `read-trace` (local, not pushed).
  `compile_and_emit_native` collects each requested instance that it compiles as another
  instance, gets its code instance from inference (`typeinf_ext`), and gives it to
  `typeinf_ext_toplevel`, which adds it to the list of the caches of the image. The code
  instance also goes into the list of the code that the image stores with no compile.
- One build of Julia: 5 min 06 s. The precompile tests: 826 pass, 1 broken, 0 fail. The compiler
  tests: 558,528 pass, 50 broken, 0 fail.
- The check of step 2 is a new test in `test/precompile.jl`: "a request for an instance that
  compiles as another instance". A process that loads the image finds the inferred code of the
  requested instance valid, with its exact result type.
- The package files have 146,489,876 bytes, against 146,492,516 bytes in S2.
- Run `stop-s4a`, with no stop, repeats S2: from the edit to the last result 2.0 / 17.3 / 35.6 s
  for W0 / W1 / W2. The compiler children need 11.2 s (B1), 21.6 s (B2), 11.4 s (W1) and 29.2 s
  (W2). The store has 383,440 kB, against 383,416 kB.

### The result of S3 and S4, after S4a

The stop works in the children and in the holders. Each holder finds the new code of each member
of its list, no test of a summary fails, and no kept code ends again. Each part of each worktree
passes before and after its change.

**The run `stop-s4h`** (an empty store, with the stop; in brackets the run `stop-s4a` with no
stop). It is one run, and it is not the measure of S6.

| | B1 | B2 | W1 | W2 |
| --- | --- | --- | --- | --- |
| The cone, with no instance of a changed method | 7,010 | 20,784 | 8,379 | 49,355 |
| The list | 6 | 2,776 | 102 | 922 |
| Its reasons: a changed method / a copy / a value / a call that can find another method / code in no image | 6 / 0 / 0 / 0 / 0 | 517 / 2,205 / 4 / 10 / 40 | 66 / 36 / 0 / 0 / 0 | 482 / 273 / 0 / 22 / 145 |
| Kept | 7,010 | 18,525 | 8,343 | 48,915 |
| Members that the child tests | 6 | 2,262 | 71 | 765 |
| The test fails, in the child and in the holder | 0 | 0 | 0 | 0 |
| Ended again | 0 | 0 | 0 | 0 |
| Members with no new machine code | 0 | 0 | 0 | 0 |
| Valid code instances of the file, in the holder | 1,106 | 4,366 | 1,135 | 1,937 |
| Jumps | 1 | 402 | 31 | 205 |
| The compiler child | 2.1 s (11.2 s) | 3.9 s (21.6 s) | 2.1 s (11.4 s) | 11.2 s (29.2 s) |
| The peak of the compiler child | 873 MB (2,332 MB) | 1,113 MB (4,589 MB) | 871 MB (1,908 MB) | 2,097 MB (5,529 MB) |
| Marks of the child | 193 (1,642) | 2,837 (3,300) | 287 (1,728) | 1,018 (6,687) |

The list of each holder has the size of the list of its child. In the child of W2, inference
needs 1.9 s, and the exit with the rest needs 10.3 s.

| The measure of the run | With the stop (`stop-s4h`) | With no stop (`stop-s4a`) |
| --- | --- | --- |
| The edit to the last result, W0 / W1 / W2 | 2.1 / 8.0 / 18.0 s | 2.0 / 17.3 / 35.6 s |
| The parts of W1 and of W2, before / after the change | 5.8 / 5.7 s, and 5.8 / 5.7 s | 5.8 / 5.7 s, and 5.8 / 5.9 s |
| The last worktree is ready | 59.0 s | 85.0 s |
| The peak of the sum of Pss after the edit | 2,755 MB | 5,971 MB |
| The processor time after the edit | 41 s | 199 s |

**Facts found and corrections made in `stop.jl` after S4a:**

1. A member whose signature has free type parameters has no method for that signature
   (`Base._which` gives nothing). The stop finds its new instance through the method in the
   place of its method (`find_new_instance`).
2. The test of the constant result uses the order of the lattice (`is_lattice_equal`). Two equal
   partial structs are two objects, and the strict test failed 120 members of W2 for them.
3. The list has the rules for a change that is not only a new body (decision 2). Section 7 keeps
   the stock walk for such a change, so the stop must not keep what that walk ended. `keep!` also
   puts a kept code instance into the list of the callers of the instance of the method in the
   place of a replaced method.
4. Kept code must be in an image (decision 2, the last rule). Without this rule, the stock check
   refused 40 code instances of the file of B2 and 119 of W2, and the holder of W2 found no new
   code for 19 members.
5. When code in no image starts the rule of the copy, the lists are too large: 3,433 in B2 and
   3,787 in W2 (run `stop-s4g`). So it joins the list after that rule.

### S5 The kept code is correct — done (2026-12-13) on the reading of the differences, the proof is open

1. Each part of each worktree passes before and after its change, as in each run of the study.
2. One run with an option `--check-stop`. A child makes the list, and then does not keep: it
   infers the whole cone again, as the child of today does. For each method instance that the
   stop keeps, it compares the new code instance with the old one: the summary, and the optimized
   source when the old one has stored source. Two sources are equal when their statements are
   equal, with a code instance taken as its method instance.
3. **The check:** no kept method instance has a different summary or a different source. A
   difference is a read that the trace does not have. Then the plan stops, and the report names
   the place of the compiler.

**The result.** Item 1 holds: each part of each worktree passes before and after its change
(run `stop-s4h`). The check of item 3 does not pass as it is written. No summary differs, but
some kept method instances have a different source. So the case of section 6 was true, and the
work stopped here until the answer of the owner below.

| The run of the check | | B1 | B2 | W1 | W2 |
| --- | --- | --- | --- | --- | --- |
| `stop-s5a`, 16 inference threads | Kept method instances | 7,010 | 18,496 | 8,343 | 48,764 |
| | With an old stored source, compared | 3,502 | 7,969 | 3,738 | 13,883 |
| | A different summary | 0 | 0 | 0 | 0 |
| | A different source, in three runs with equal input (the record holds the third) | 0 | 1 | 0 | 6, 6 and 12 |
| `stop-s5b`, 1 inference thread | A different summary | 0 | 0 | 0 | 0 |
| | A different source | 0 | 1 | 0 | 6 |

**No difference is a read of the change.** The sentence of item 3, "a difference is a read that
the trace does not have", does not hold for the stock compiler. The source that inference makes
for a method instance depends on where the code of a callee comes from: from the same inference
run (a local result), or from the cache. The old code and the new code of the check differ in
this, for callees that the change did not touch. The facts:

- The number of the differences changes between runs with equal input (6, 6 and 12 in W2). A
  read of the change can not do that.
- The one difference of B2 has the reverse direction in W2: the old code of B2 holds a copy and
  its new code holds a call, and in W2 the old code holds the call and the new code the copy.
- In each difference, the statements that differ come from a callee whose body the change did
  not touch. The check writes the two sources and the reads of each difference
  (`check-source-N-old-H.txt`, `-new-`, `-reads-` in the records of `stop-s5a` and `stop-s5b`).

**The two places of the compiler** (both are stock code, and the branch `read-trace` did not
change them):

1. `const_prop_methodinstance_heuristic` in `Compiler/src/abstractinterpretation.jl`. Inference
   gives the constant arguments of a call to the callee only when it has the local result of the
   callee, and it has that result only when the same run inferred the callee. This gives 7 of
   the 12 method instances with a difference:
   - `ProjecturedPlatformTest._make_sized_picture_file(::String, ::Int64, ::Int64)` sets the
     field `natural_size` of an image. With the constant, `find_declared_field_type` runs at
     compile time, the body of `setproperty!` is small, and the caller holds a copy of it.
     Without the constant, the caller holds a call of `setproperty!`.
   - `_is_no_edit(::CompoundOperation)` calls `all(_is_no_edit, operations)`, and five instances
     of `is_undo_step` hold a copy of it. With the constant function, the code calls
     `Base._all(_is_no_edit, ...)`. Without it, the code calls the keyword body of `all`. These
     6 are in one of the three runs with 16 threads, and not in the run with 1 thread.
2. `retrieve_ir_for_inlining` for a local result, in `Compiler/src/ssair/inlining.jl`. The
   inline step runs `cfg_simplify!` on a local result before the copy, and copies a stored source
   as it is. This gives the other 5, all of `ReferenceModule`: `concat_references`,
   `_take_leading_steps`, `_make_copied_rest`, and two instances of `_fold_reference_types`.
   Their two sources have equal statements, in another order of the blocks, for the copy of the
   constructor `EmptyReference(::Any)`.

**What this means for the stop.** The check of item 3 can not tell a read that the trace lacks
from this property of the compiler, so it does not prove what it was made to prove, and it does
not disprove it. What the runs show: no summary differs for 82,613 kept method instances, each of
the 12 method instances with a difference has a cause that is not the change, and each part
passes with the kept code.
A check that proves more needs one of these, and each is a decision of the owner:

- The differences are read one by one, as here, and the check passes when each has a cause that
  is not the change.
- The compiler of the branch `read-trace` makes one source for a method instance, from the cache
  or from a local result. That is a change of the two places above, and a new build of each
  package file.

**The answer of the owner (2026-12-13).** To the question "Do I take the check of S5 as passed
on this reading, and run the measure (S6) and the write-up (S7)?", the owner said: "yes but
correctness is important so we should return to this question, no?". So S6 and S7 run. The proof
that the kept code is correct stays open: the reading shows that these differences do not come
from the change, and it does not prove that the trace has each read. The owner returns to this
question before the stop is used for more than this study.

### S6 The measure — done (2026-12-13)

1. Two runs with the stop: one with an empty store of its own, and one with that store full.
2. The measures are those of section 5, and for each compiler child its time, its processor
   time, its peak and the code instances of its file.
3. **The result** is a table of the stop against the runs of S2 with no stop, against the base
   of S1, and against the stock way.

**The result.** The runs are `stop-s6a` (an empty store) and `stop-s6b` (that store full). Each
ran alone on the machine, in a job with 18 cores. Where a cell has two numbers with "and", the
first is the run with the empty store.

| The measure | The stock way | The base (S1) | The trace, no stop (S2) | The stop (S6) |
| --- | --- | --- | --- | --- |
| The edit to the last result, W0 | 56.4 s | 1.9 s | 1.9 s | 2.1 s |
| The same, W1 | 26.1 s | 17.5 to 18.1 s | 17.4 to 17.6 s | 7.9 to 8.1 s |
| The same, W2 | 113.9 s | 34.3 to 35.1 s | 35.4 to 35.5 s | 18.1 to 18.2 s |
| The three worktrees are ready | 284.6 s | 83.3 and 12.7 s | 86.8 and 12.5 s | 58.6 and 13.0 s |
| The peak of the sum of Pss in the setup | 8,613 MB | 7,501 and 2,868 MB | 7,534 and 3,308 MB | 7,737 and 2,729 MB |
| The peak of the sum of Pss after the edit | 12,033 MB | 5,839 to 5,990 MB | 5,613 to 5,889 MB | 2,793 to 3,129 MB |
| The sum of Pss at rest | 8,585 MB | 744 to 911 MB | 810 to 973 MB | 1,002 to 1,015 MB |
| The processor time of the setup | 946 s | 376 and 23 s | 380 and 23 s | 251 and 23 s |
| The processor time after the edit | 301 s | 198 to 200 s | 195 to 199 s | 40 to 41 s |

| The compiler child of | Time, no stop then the stop | Processor time | Peak | Code instances of its file |
| --- | --- | --- | --- | --- |
| B1 | 11.4 s, then 2.1 s | 33.4 s, then 2.4 s | 2,339 MB, then 866 MB | 8,234, then 1,106 |
| B2 | 21.8 s, then 3.9 s | 99.1 s, then 5.8 s | 4,611 MB, then 1,107 MB | 22,786, then 4,366 |
| W1 | 11.8 s, then 2.1 s | 32.6 s, then 2.5 s | 1,904 MB, then 862 MB | 9,626, then 1,135 |
| W2 | 29.0 s, then 11.4 s | 147.4 s, then 23.4 s | 5,186 MB, then 2,000 MB | 49,755, then 1,937 |

- The stop is better than the stock way in each measure.
- Against the runs with no stop, the stop halves the time of the medium and of the large change,
  the peak after the edit, and it takes a fifth of the processor time after the edit.
- It is not better at rest: the sum of Pss is 29 to 205 MB higher than with no stop. The cause is
  not examined.
- The small change needs 2.1 s against 1.9 s. Its change reaches no part.
- In each run, each of the 46 runs of a part has the result `done`, with 1,902 passed checks, 0
  fail and 0 error. No test of a summary fails, no kept code ends again, and each code instance
  of each file is valid in its holder.
- In the child of W2, inference needs 2.1 s of the 11.4 s, and the exit with the rest 10.5 s.
  What the exit does in that time is not examined.

### S7 The result goes into the study — done (2026-12-13)

1. The study gets the result: `documentation/study/one-server/equal-summary/README.md`, the
   guide of the probe (`holder-tree/README.md`), and the records of the runs.
2. This plan gets the result of each step and the facts found in the work, and moves to
   `plan/done`.
3. The report names what stays for the owner to judge: the worktree of Julia, its branch, and
   the new package files.

**The result.** The study of the stop has a section "The third probe: the stop in the tree of
holders". The guide of the probe has the paragraph "The stop in the tree" and the files. The
main study names the result and what is open. The records of the runs `stop-s4a`, `stop-s4h`,
`stop-s5a`, `stop-s5b`, `stop-s6a` and `stop-s6b` are in `holder-tree/record/equal-summary`.

What stays for the owner to judge:

- The worktree `julia-read-trace` with the branch `read-trace`: three local commits
  (`b3e9d391a0`, `b6021b5517`, `7affc5401f`), not pushed.
- The package files that this Julia made, in the depot
  `/var/tmp/projectured-julia-copy-parent-depot`.
- The open question of S5: the proof that the kept code is correct.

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

The count of the first probe says what the stop can change. It used the rule over the stored
data. The count with the trace is not known, and S3 gives it:

| The change | The cone, with the changed methods | Need new code | With old machine code, of the ended ones |
| --- | ---: | ---: | ---: |
| B1 | 7,016 | 44 | 21 of 2,949 |
| B2 | 21,272 | 3,393 | 979 of 6,784 |
| W1 | 8,445 | 153 | 79 of 3,502 |
| W2 | 49,676 | 9,395 to 9,687 | 1,913 of 13,514 |

## 6. What can stop the probe

When one of these is true, the work stops at that step, and the report says what Julia must
change. The plan gets no new step for a way around it.

- A place of the compiler or of the code generator takes a copy or a value, and no code of
  `Compiler/src` can see it.
- The list from the trace holds most of the cone of the large change. Then the stop gives no
  gain, and the later steps do not run.
- The stock check of the new code of a file refuses code that names kept code.
- A member of the list has machine code that is shorter than the jump, or an image has more
  than one copy of a function for different processors.
- The test of the summary fails for many members, so the way back of decision 7 ends most of the
  cone again.
- The check of S5 finds a kept method instance with different code.

## 7. Not in this plan

- An exact proof that the kept code is correct. The check of S5 is not exact with the stock
  compiler, and the owner said that we return to this question (S5). After the plan, on
  2026-12-13, an audit of each place that reads a callee went into the study of the stop
  ("The audit: each place that reads a callee"): five doors, with a rule for each that the
  assistant proposes. No rule is in the code. On the owner's yes, one run counted what each rule
  takes away from the kept code (`rule-4`, "The count of what each rule takes away"), and a
  probe shows the door of a call with the old method instance (`trace/old_instance_probe.jl`),
  with a mode `forward` that closes it in the probe.
- Each other change of Julia: a walk that ends only the list, and a function of Julia for the
  jump.
- A push of the new branch of Julia, and a change of the tree `julia-compiler-server-1.14`.
- The code of the product in `src/`.
- A change of a signature, a deleted method, and a change of a binding or of a type: the stock
  walk stays for them.
- A write of a jump while a thread runs code of the project.
- The whole platform suite, and the suites of the domains.
