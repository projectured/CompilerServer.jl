# The stop closes each door that the read found

> **Status (2026-12-14): approved, in work.** The owner said "yes, implement the plan".
>
> The owner said "yes, write the plan for the rules" to the question "Do you want me to write a
> plan that puts the rules of D6, D7 (in the compiler) and N6 into the stop, or go on to the exit
> of the compiler child first?".

## 1. What this plan does, and why

The goals of the session, in the words of the owner: "more efficient use of resources and
shortening the development cycle" (2026-12-10), "we need to beat the stock method in every
measure" (2026-12-12), and "correctness is important" (2026-12-13). This plan is for the third
goal. It keeps the bars of the first two (section 6).

- **The problem.** The stop of a change at an equal summary keeps the code of a caller when the
  summary of each changed callee is equal. The read of the places that the audit did not read
  (`plan/done/the-places-that-the-audit-did-not-read-get-a-read.md`) found two doors, where kept
  code runs an old body, and one case that is not sure. A probe shows each door. No rule of the
  stop closes them:
  - **D6.** A generated body keeps the expansion of a macro of an old world.
  - **D7.** In an image, the pass of an atomic modify copies a callee of the function of the
    modify into the caller. The trace of the caller does not name that callee.
  - **N6.** When a jump at an old entry fails, new code of the loaded file can stay bound to that
    entry.
- **This plan gives each of the three a rule.** The rules of D6 and N6 go into `stop.jl` of the
  study. The rule of D7 is a change of the compiler of Julia, on a new local branch: the trace of
  a caller names each callee that the pass can copy.
- **This plan shows each rule with a run.** Each probe of a door gets the cases of its rule, and
  with the rules each case gives the result of stock. The tree then runs with the rules, with the
  check of the kept code, and with a new option that makes each jump fail.
- **This plan gives no proof.** Section 8 names what stays open.

## 2. The facts

The facts of the three places are in the study
(`documentation/study/one-server/equal-summary/README.md`, "The read of the places that the audit
did not read"). The facts below are those that the rules rest on. The assistant read the second
group for this plan (2026-12-14), in the tree `julia-current-code` at `579d3af441`.

**From the study:**

- **D6.** Each generator stub runs the generator in the world of the definition. The lowering of
  the generated body expands its macros in a later world, and no stored edge names a macro. In
  the probe `trace/generator_macro_probe.jl`, stock gives `made(1) = 100` after the change, and
  the keep gives 1.
- **D7.** The pass `ExpandAtomicModifyPass` inlines the helper of the code generator, the
  function of the modify, and at most two more levels: the function that the last one calls with
  the old value, if its body is in the module (`llvm-expand-atomic-modify.cpp:359-396`). In the
  probe `trace/atomic_copy_probe/`, the machine code of `change_through!` in the package file is
  `lock xadd` with no call, and its trace names only `apply_noinline`.
- **N6.** The link can bind new code of a file to the old entry of a member: the slot of a thunk
  (`staticdata.c:2925-2931`) or an equal code instance (`aotcompile.cpp:1175-1177`). The stop
  computes the callers of a member before the load, so new code of the file is not in that table.
  The count of failed jumps is 0 in each run.

**Read for this plan:**

- **Inference runs the generator for each new frame.** A frame gets the code of a generated
  method from `retrieve_code_info` (`Compiler/src/inferencestate.jl:695`), which calls the
  generator again (`get_staged`, `Compiler/src/utilities.jl:83-104`). The runtime stores the
  generated code only for the interpreter, for a `Core.CachedGenerator`, and for a body with an
  opaque closure (`jl_code_for_staged`, `src/method.c:771-900`). So a frame of a generated method
  with constant arguments, in the inference of a caller, also runs the generator.
- **The trace has one kind for a copy.** A copy of the stored source of a callee and a copy of a
  new frame of the callee are both `READ_COPY` (`Compiler/src/types.jl:215-251`). The trace of a
  caller also holds the reads of each local frame.
- **The bodies of a module come from one list.** The compile ahead of time collects a list of
  code instances with their sources (`compile!`, `Compiler/src/typeinfer.jl:2355-2443`), and the
  code generator emits only those bodies (`aotcompile.cpp:1250-1281`). The JIT step collects the
  same kind of list (`add_codeinsts_to_jit!`, lines 2271-2338). `collectinvokes!` puts the
  function of each `:invoke_modify` into the list (lines 2149-2171).
- **One more body comes from the always-inline path.** The helper of an atomic modify asks for
  the body of the function of the modify with private linkage (`emit_invoke` with
  `always_inline`, `codegen.cpp:7824`; `emit_always_inline`, lines 11078-11135). No other call
  asks for it. In the JIT that body comes from the stored source of the code instance
  (`jl_get_method_ir`). The trace names that function as a copy already.
- **Each atomic modify goes through one place of the code generator.** `typed_store` makes the
  helper and the call of `julia.atomicmodify` (`cgutils.cpp:2951-2958`).
- **The inline step does not hold each source.** `handle_modifyop!_call!`
  (`Compiler/src/ssair/inlining.jl:1591-1602`) has the code instance of the function of the
  modify. It does not know which bodies the compile puts into one module.
- **The image data are written before the passes run.** `jl_create_system_image` writes the data
  of the image (`src/precompile.c:142`), and `jl_dump_native` runs the passes after it (line
  173). So a pass can not add to the trace of an image.
- **The stop today.** `compute_stop` puts a method instance of the cone into the list when its
  method has a generator that is not a standard stub (`has_own_generator`, `stop.jl:423-428`).
  `write_jumps!` ends the kept callers of a member with an old entry that takes no jump
  (`end_callers_again!`, lines 876-891, 990). `stop_in_holder!` has the code instances of the
  file in `internal` (lines 1086-1115).

## 3. The alternatives

| The door | Alternative | Correct? | Cost |
| --- | --- | --- | --- |
| D6 | A generated method instance of the cone goes into the list | Not for a caller that holds a copy of a new frame of a generated method that is not in the cone | a count of the list |
| D6 | The same, and a method instance of the cone whose trace names a copy of a generated instance | Yes. It takes more than needed: also a copy of the stored source | a count of the list |
| D6 | A new kind of trace entry for a frame that ran a generator | Yes, exact | a change of the form of the trace |
| D7 | The inline step writes the entries (the form of the study) | Only when it can read each source, and it does not know the module | a change of the compiler |
| D7 | The step that gives the sources to the code generator writes the entries | Yes: it reads the sources that the code generator reads | a change of the compiler, new package files |
| D7 | A rule over the stored edges, two levels below each copy | Yes. It takes more callers than needed | no change of Julia |
| D7 | The pass reports what it copied | Yes, exact | a change of the order of the image write |
| D7 | An image gives each code instance a safepoint at its entry | Yes | stock code of an atomic modify gets slower |
| N6 | The code instances of the file that name a member with no jump end at the load | Yes, with the repeat of decision 5 | a scan of the edges of the file, only when a jump fails |
| N6 | A failed jump ends the whole stop of that load | Yes | each kept caller ends for one failed jump |

## 4. The decisions

1. **The three rules go into the stop (the owner's yes).** The owner said yes to a plan that puts
   the rules of D6, of D7 in the compiler, and of N6 into the stop.

   The next decisions are proposed by the assistant.
2. **The rule of D6 has two parts.**
   - *Part a.* A method instance of the cone whose method has a generator goes into the list.
     The type of the generator makes no difference. This takes the place of
     `has_own_generator`.
   - *Part b.* A method instance of the cone whose trace names an instance of a method with a
     generator as a copy goes into the list. The study did not have this part. A caller that
     stock infers again runs the generator again in each frame with constant arguments, and the
     trace can not tell such a copy from a copy of the stored source.
   - The counts are `stop_generator` and `stop_generator_copy`.
   - *Rejected for this plan:* a new kind of trace entry. It is exact, but it changes the form of
     the trace. Step C5 counts what part b takes away, and section 7 says when that count stops
     the work.
3. **The rule of D7 goes where the compiler gives the sources of a compile to the code
   generator.** This is the end of the compile ahead of time (`typeinf_ext_toplevel` for a list
   of methods) and the JIT step (`add_codeinsts_to_jit!`).
   - For each code instance of the list whose source has a statement `:invoke_modify`, the trace
     takes a copy entry for each callee of level 1 and of level 2.
   - Level 1 is each callee that a statement `:invoke` names in the source of the function of
     the modify. Level 2 is the same for the source of each callee of level 1.
   - The step reads a source where the code generator reads it: the list of the compile, or the
     stored source of the code instance. A callee with no source there has no body in the
     module, so the walk does not go below it.
   - A code instance with no trace stays with no trace.
   - `stop.jl` needs no change for D7: the rule of the copy reads the new entries.
   - *Why not the inline step:* it does not hold each source, and it does not know the module.
   - *Why also the JIT step:* in the JIT, a safepoint at the entry of each body stops the pass.
     With the rule at both places, the trace does not rest on that safepoint.
   - *Rejected:* the rule over the stored edges (it takes more callers), the report of the pass
     (the image data are written before the passes run), and the safepoint in an image (stock
     code gets slower).
4. **The depth of the rule of D7 is the depth of the pass: two levels.** A comment at the
   constant in the compiler names the pass and its limit. Step C1 shows the depth with a chain of
   calls. *Rejected:* each level with no limit. It does not depend on the constant of the pass,
   but it takes each callee below a large function.
5. **The rule of N6 repeats until it adds no member.** After `write_jumps!` in a holder:
   - For each member with an old entry that takes no jump, each code instance of the file whose
     edges name the member ends, with the walk of the runtime. Its last world is the world
     before the load, so no call runs it.
   - A member whose new code ended in this way leads to no valid code. Its kept callers end
     again, and it is a member with no jump for the same rule.
   - The count is `stop_file_code_ended`.
   - *Rejected:* one failed jump ends the whole stop of the load.
6. **A new option of the tree makes each jump fail.** With `--refuse-jumps`, `write_jumps!`
   writes no jump, and each old entry counts as an entry that takes no jump. The option is for
   one run, which shows the way back of D5 and the rule of N6 for each member with old machine
   code. No run made a jump fail until now, so that way never ran in the tree.
7. **The branch of Julia.** The change goes on a new local branch `atomic-copies`, made from
   `current-code` (`579d3af441`), in the worktree `julia-atomic-copies`. The built tree of
   `julia-current-code` is copied into it, with the links of `usr/share/julia` set to the new
   tree. No other tree of Julia changes. Nothing is pushed: a push needs the owner's word.
8. **The tests of Julia.** The tests `Compiler`, `precompile`, `worlds` and `atomics` run on the
   new build. Two new tests check the trace of a caller with a chain of calls below an atomic
   modify: one in `Compiler/test/inference.jl` for the JIT step, and one in `test/precompile.jl`
   for a package file.
9. **The depot and the records.** The tree of holders runs with the new Julia in the depot of
   `projectured-julia-copy-parent`. The package files of that depot compile again for the new
   system image. The records of the earlier runs stay the base of each comparison. Each new
   record goes into `holder-tree/record/equal-summary/` with a name that starts with `close-`.

## 5. The steps

Each run of the tree is the run of the plan of the change of Julia (`drive.py server` with
`config-platform-folders.json`, the store, only the reached parts, the level 1 of optimization,
the options `--infer-threads 16` and `--stop`), in one job of `bounded-run`.

### C1 The probes get the cases of the rules — done (2026-12-14)

1. ~~In `trace/generator_macro_probe.jl`, add the case `constant`: a caller calls the generated
   function with a constant argument, and calls the changed callee itself. The generated body
   does not call the changed callee, so the generated instance is not in the cone.~~ Done, in a
   new probe: `trace/generator_stop_probe/`, with the package `GeneratorProbe` (see the facts).
2. ~~In `trace/atomic_copy_probe/`, add a chain: the function of the modify calls a callee of
   level 1, which calls one of level 2, which calls one of level 3, each with a call-site
   `@noinline`. Add a mode `keep`: a process loads the package file, gives `add_value` a new
   body with an equal summary, and applies the keep and the jumps of `stop.jl`.~~ Done. The mode
   has the name `stop`. The change gives `add_value` and `level_2` each a new body that adds 100.
3. ~~Run each probe with the Julia of `current-code` and store the output.~~ Done: the records
   `close-1-generator` and `close-1-atomic`.
4. **The check — it holds.** The machine code of `change_chain!` has one call, of `level_3`, and
   one `lock cmpxchg`. So the pass copied `apply_chain`, `level_1` and `level_2`, and level 3 is
   a call.
5. **The result:** each door shows with the code of `stop.jl` on code of a package file.

   | The case | Before the change | Stock | The stop of today |
   | --- | --- | --- | --- |
   | `made(1)`, each stub | 1 | 100 | 1: `made` is kept |
   | `call_constant(2)`, each stub | 3 | 102 | 3: `call_constant` is kept |
   | `change_direct!(Box(1), 2)` | `1 => 3` | `1 => 103` | `1 => 103`: in the list by the copy |
   | `change_through!(Box(1), 2)` | `1 => 3` | `1 => 103` | `1 => 3`: kept |
   | `change_chain!(Box(1), 2)` | `1 => 3` | `1 => 103` | `1 => 3`: kept |

*Facts found in C1:*

- **The stop keeps only code of an image.** In one process, the code of a script is in no image,
  so `compute_stop` puts it into the list as quiet code. The probe of the read
  (`generator_macro_probe.jl`) made its code valid again by hand. So the cases of the rules go
  into a probe with a package file, and the file `trace/stop_in_process.jl` applies the functions
  of `stop.jl` in the order of a holder: `compute_stop`, `keep!`, new machine code for each
  member, `test_summaries!`, `write_jumps!`.
- **Part b of the rule of D6 is needed.** In the case `constant`, stock runs the generator again
  for the frame with the constant argument, and `call_constant(2)` gives 102. The trace of
  `call_constant` names `made_apart(::Int)` as a copy, and `made_apart` is outside the cone.
- **A value of a run hides the case.** The first form of the case called `step(2)`. Inference ran
  that call at compile time, so the trace had `step` as a value, and the rule of the value put
  the caller into the list. The case now calls `step` with an argument that is not constant.
- **A call in the probe must go through dispatch.** The first form of the atomic probe called the
  callers from one function. After the change, Julia compiled that function again with a copy of
  `change_through!`, so the machine code of the file did not run. The probe now calls each
  caller with `Base.invokelatest`.

### C2 The change of Julia — done (2026-12-14)

1. ~~Make the branch and its worktree (decision 7).~~ Done: the worktree
   `/home/projectured/workspace/julia-atomic-copies` with no checkout, the built tree of
   `julia-current-code` copied into it, and the five links of `usr/share/julia` set to the new
   tree.
2. ~~Write the rule of decision 3 and decision 4 in `Compiler/src/typeinfer.jl`, and the two tests
   of decision 8.~~ Done:
   - `Compiler/src/typeinfer.jl`: `trace_atomic_modify_copies!` with the constant
     `ATOMIC_MODIFY_COPY_LEVELS = 2`. It runs at the end of the compile ahead of time
     (`typeinf_ext_toplevel` for a list of methods), and in `add_codeinsts_to_jit!` before the
     call of the code generator.
   - `Compiler/src/stmtinfo.jl`: `add_copy_reads!` adds method instances to the copies of a
     trace.
   - `Compiler/test/inference.jl`: 8 checks, for the JIT step and for `add_copy_reads!`.
     `test/precompile.jl`: 1 check, for a package file.
3. ~~Make one build of Julia.~~ Done: 5 min 09 s. The commit is `54856e2c7e` on `atomic-copies`
   (local, not pushed). The build reports `579d3af441*`: it is from the work tree before the
   commit.
4. **The check — it holds.** Each test passes:

   | The tests | `current-code` | `atomic-copies` |
   | --- | --- | --- |
   | `worlds` | 235 pass | 235 pass |
   | `precompile` | 828 pass, 1 broken | 831 pass, 1 broken |
   | `atomics` | 12,333 pass, 1 broken | 12,333 pass, 1 broken |
   | `Compiler` | 549,173 and 554,106 pass, 50 broken (J1) | 554,518 pass, 50 broken |

   - `precompile` has 3 more checks: the new one, and 2 of the loop over the cache files of
     the package `Test`, of which the new tree has 8 and the old tree 6.
   - `Compiler` has the 8 new checks. Its count moves between runs, because two of its files
     check random graphs.
   - The first run did `worlds`, `precompile` and `atomics` in one job and gave 13,401 pass and
     4 broken: 2 pass and 2 broken more than the sum of the three. The runs of each test alone
     give the counts of the table. The cause was not examined. The loop over the cache files
     of `Test` can be the cause: the other tests compiled `Test` at the same time.

*Facts found in C2:*

- **The rule runs after the whole compile, and finds a source by its method instance.** The
  compile takes a caller from its queue before its callees. When a callee has no stored source,
  the compile infers it again later, as another code instance of the same method instance. So
  the sources of the callees are complete only at the end.
- **The function of the modify can have no source in the list.** In the JIT, the always-inline
  path reads the stored source of a function that is already compiled. The rule reads that source
  too.
- **The change adds only to the trace.** It changes no source and no machine code, so no C file
  changed, and the static analysis has nothing to check.

### C3 The rules in the stop — done (2026-12-14)

1. ~~Write part a and part b of decision 2 in `compute_stop`.~~ Done: `has_generator` takes the
   place of `has_own_generator`, and the scan of the traces counts `stop_generator_copy`.
2. ~~Write the rule of decision 5 in `stop_in_holder!`, and the option of decision 6 in
   `holder_tree.jl` and `drive.py`.~~ Done: `end_file_code!` runs after `write_jumps!`, which now
   answers the members with no jump. `holder_tree.jl` reads `--refuse-jumps`. `drive.py` needs no
   change: an option of the tree goes through `serve_args` of the configuration.
3. ~~Add the checks to `check_rules.jl`: part a, part b, a method instance of the cone with no
   generator and no such copy stays out, and the rule of N6 with its repeat on data that the
   check makes.~~ Done: 13 new checks, and the 3 checks of a generator of its own are gone.
4. **The check — it holds.** Each of the 40 checks of `check_rules.jl` passes with the Julia of
   `atomic-copies`.

*Facts found in C3:*

- **The rule of N6 needs each reason for no jump.** `write_jumps!` had four cases with no jump,
  and put only two of them into the way back: an entry that is not aligned and a write that
  fails. For a member with no new machine code or with another form of the entry, the test of
  the summaries ended the kept callers before. New code of the file is no kept caller, so the
  rule of N6 needs these members too. `write_jumps!` now puts each of the four cases, and a
  refused jump, into the way back.
- **A code instance ends with the last world before its first.** The runtime checks that the
  last world of ended code is not below its first world minus 1 (`invalidate_code_instance`,
  `src/gf.c`). The plan said "the world before the load". A code instance of the file has the
  world of the load as its first world, so the two are the same.

### C4 The probes with the rules — done (2026-12-14)

1. ~~Run the generator probe with the rule of `stop.jl` in each case, with the two stubs.~~ Done:
   the record `close-4-generator`.
2. ~~Run the atomic probe with the Julia of `atomic-copies`.~~ Done: the record `close-4-atomic`.
3. **The check — each item holds:**
   - Each case of the generator probe gives the result of stock: `made(1) = 100` and
     `call_constant(2) = 102`, with each stub. `made` is in the list by part a, and
     `call_constant` by part b (`stop_generator = 1`, `stop_generator_copy = 1`).
   - The trace of `change_through!` names `add_value`. The trace of `change_chain!` names
     `apply_chain`, `level_1` and `level_2`, and not `level_3`. The machine code of the file is
     the same as in C1: the change of the compiler adds only to the trace.
   - The mode `stop` of the atomic probe gives the result of stock: each caller returns
     `1 => 103`. `change_through!` and `change_chain!` are in the list by the rule of the copy.

### C5 The tree with the rules

1. One run with an empty store (`close-5`). It is the first run with the new system image, so
   its setup compiles the package files again.
2. **The check:**
   - Each test part ends with `done`.
   - The stock check refuses no code, no part compiles an old body, and no load adds one.
   - No member fails the test of the summaries.
3. **The result:** the counts `stop_generator`, `stop_generator_copy` and `stop_copy`, and the
   kept code of each holder, against `current-5a`.

### C6 The way back when each jump fails

1. One run with an empty store and `--refuse-jumps` (`close-6`).
2. **The check:** each test part ends with `done`, the count `jumps` is 0, and the stock check
   refuses no code.
3. **The result:** the counts `jump_ended_again` and `stop_file_code_ended`, the kept code of
   each holder, and the time of the last result of each worktree. This time has no bar.

### C7 The check of the kept code

1. One run with `--check-stop` (`close-7`).
2. **The check:** the kept method instances with a different source are among those of
   `current-4` (1 in B2, 12 in W2), and none has a different summary.

### C8 The measure

1. One run with an empty store (`close-8a`), and one run with the full store (`close-8b`).
2. **The check:** each bar of section 6 holds.

### C9 The result goes into the study

1. Write the rules, the probes, the counts and the measure into `equal-summary/README.md`. The
   facts of section 2 that the study does not have go there too. Update the lines of
   `holder-tree/README.md`, `one-server/README.md`, `design/tour-server.md` and
   `plan/pending/README.md` that say that the rules are proposed.
2. Move this plan to `plan/done/`.

## 6. The measures and their bars

The numbers are those of the records (1 MB = 1,024 kB).

| The measure | The stock way | The tree with no stop (`stop-s2a`, `stop-s2b`) | The stop, empty store (`current-5a`) | The stop, full store (`current-5b`) |
| --- | --- | --- | --- | --- |
| The edit to the last result, W0 / W1 / W2 | 56.4 / 26.1 / 113.9 s | 1.9 / 17.4 to 17.6 / 35.4 to 35.5 s | 2.2 / 8.2 / 18.3 s | 2.2 / 8.1 / 18.5 s |
| The three worktrees are ready | 284.6 s | 86.8 and 12.5 s | 58.5 s | 13.5 s |
| The peak of the sum of Pss after the edit | 12,033 MB | 5,613 to 5,889 MB | 2,812 MB | 2,974 MB |
| The processor time after the edit | 301 s | 195 to 199 s | 40 s | 41 s |

The bars of C8:

- Each measure of `close-8a` and `close-8b` is better than the stock way.
- The last result of each worktree comes at most 10 % later than in `current-5a` and
  `current-5b`.

What the rules can change:

- Part b of the rule of D6 takes each caller of the cone that holds a copy of a generated
  instance. `Base.structdiff` has a generator (`base/namedtuple.jl:448-449`), and the lowering
  of a function with named arguments and a rest calls it. So this count can be large.
- The rule of D7 adds entries only for a caller with an atomic modify.
- The rule of N6 runs only when a jump fails.

## 7. What can stop the work

When one of these is true, the work stops at that step, and the report says what was found. The
plan gets no new step for a way around it.

- In C1, the chain shows a copy of level 3. Then the read of the pass is wrong.
- In C2, a test of Julia fails, and the cause is the change.
- In C4, a case of a probe gives a result that is not the result of stock.
- In C5, a check fails, or the kept code of a holder is more than 10 % below `current-5a`. The
  report then gives the count of each part of the rule of D6. The exact form of part b, a new
  kind of trace entry, is then the next proposal.
- In C6, a test part fails.
- In C7, a kept method instance that is not in `current-4` has a different source or summary.
- In C8, a bar of section 6 does not hold.

## 8. Not in this plan

- A proof that the kept code is correct. These stay open: an image for more than one processor
  target, the passes that a plugin of LLVM registers, the two inputs that the stop does not
  compare (`JULIA_LLVM_ARGS` and `gcstack_arg = 0`), and the check of the kept code, which is
  not exact with the stock compiler.
- A new kind of trace entry for a frame that ran a generator (decision 2).
- The exit of a compiler child, and the sum of Pss at rest.
- A push of a branch, a change of the tree `julia-compiler-server-1.14`, and the code of the
  product in `src/` of this repository.
