# A caller of the current world gets the current code

> **Status (2026-12-13): done.** The owner said "yes, implement the plan". Each step is done:
> J1 (the change of Julia, `579d3af441` on `current-code`, local), J2 (the probe), J3 (the stop
> with the new Julia, `current-3`), J4 (the check of the kept code, `current-4`), J5 (the
> measure, `current-5a` and `current-5b`), J6 (the study). Nothing is pushed. The proof that the
> kept code is correct stays open (section 8).
>
> The owner said "yes, write the plan" to the
> question "Do I write that plan now, and wait for your approval before I change any code?".
> Before that, after the stop of T4 of the plan of the doors, the owner asked "I want to make it
> correct, why not a change in Julia?". The owner said "I agree with the proposal" to the rule
> of decision 1, and "change the rule that no change in Julia, it depends on the alternatives".

## 1. What this plan does, and why

The stop of a change at an equal summary keeps code that names old code: an instance of a method
that the change replaced, or code that the change ended. The plan of the doors
(`plan/done/the-stop-closes-each-door-that-the-audit-found.md`) made that old code lead to the
new code with a jump and a forward. It stopped at T4, by its section 6.

- **The problem.** Julia compiles old code when a kept caller calls it, and the old body then
  runs. The forward of T4 copies the machine code of the new code into the old code. In the run
  `door-4`, 2 / 2 / 37 / 248 members of B1 / B2 / W1 / W2 have new code with no pointer of the
  call at the load, so the forward has nothing to copy. Each one is an instance of an old method,
  and 247 of the 248 in W2 have a signature that is not concrete. The way back for them ends 91 %
  of the kept code in B1 and 98 % in W2, and W2 gets its last result at 102.4 s, against 35.4 s
  with no stop.
- **This plan changes Julia at the place where the old body is made.** The runtime, the JIT and
  the compile ahead of time compile only code that is valid in the world that they compile for.
  A caller of the current world that asks for an instance of a replaced method, or for ended
  code, gets the current code. A caller of an old world keeps the behaviour of stock.
- **The stop then needs no forward.** The jumps stay: machine code that already exists calls an
  old entry with no step of Julia between.
- **This plan takes over T5, T6 and T7 of the plan of the doors:** the check of the kept code,
  the measure, and the study. At its end both plans go to `plan/done/`.
- **This plan gives no proof.** The places that the audit did not read stay open (section 7).

## 2. The facts

**Where Julia makes the old body.** Three places compile code for a method instance. Each one
can compile an old body for a caller of the current world.

| Place | What it does now with old code |
| --- | --- |
| The runtime: `jl_compile_method_very_internal` (`src/gf.c`), from `jl_invoke` and from `jl_compile_method_internal` | It takes valid machine code of the instance. When there is none, it infers the instance (`jl_type_infer`), and for an instance of a replaced method that infers the old method. |
| The JIT step: `add_codeinsts_to_jit!` (`Compiler/src/typeinfer.jl`) | For each callee of a direct call, it compiles the code instance from its source. With no source, it infers the method instance of the callee again (`typeinf_ext`). Ended code with source gives the old body (T1). An instance of a replaced method gives the old body either way. |
| The compile ahead of time: the loop of `typeinf_ext_toplevel` over a work list (`Compiler/src/typeinfer.jl`) | The same for each callee. T1 shows this: the exit of the compiler child of W2 put the old body of `setindex!(::Cell, ::MTaskExecution)` into its file. |

**What a call of code that is not compiled does.** When the code of a direct callee is not
compiled, the JIT links the call to a trampoline (`emit_tojlinvoke`, `linkCallTarget` in
`src/jitlayers.cpp`). The trampoline calls `jl_invoke` with the method instance of the callee, so
the call comes to the runtime. The compile ahead of time links such a call in the same way. So a
rule in the runtime covers each call of a callee that the JIT and the compile ahead of time do
not compile.

**Where Julia knows a replacement.** In this fork, a replaced method stays in the method table.
The new method beats it by recency (`jl_method_table_insert`, `src/gf.c`: "The replacement
strictly beats the replaced method"). The insert knows both methods. It clears the bit
`METHOD_SIG_LATEST_WHICH` of the replaced method and ends the callers of the replaced method.

**Stock code never asks for such code.** In stock Julia, code that is valid in a world does not
name code that is ended in that world, or an instance of a method that is replaced in that world:
the invalidation ends such code. Only kept code does this. So I expect the rule to change nothing
for stock code. Step J1 tests this with the tests of Julia, and step J2 with a caller of an old
world.

**What the stop does now** (the record `door-4`). It writes a jump at each old entry, gives old
code with no machine code the forward, makes the ended code of an old instance valid again, and
runs the way back when the new code of a member has no pointer of the call.

## 3. The alternatives

The rule of the owner, 2026-12-13: a change of Julia is one alternative. The comparison chooses.

| Alternative | Correct? | Cost |
| --- | --- | --- |
| The forward in the holder (T4 of the plan of the doors) | Only for a member whose new code has machine code at the load | The way back ends 91 to 98 % of the kept code: stopped |
| The holder compiles the new code of such a member at the load | Only for the members that the stop knows. Not known if Julia can compile code for a signature that is not concrete in this way | Compile time at each load |
| The holder reads the source of each kept caller for its direct calls | Code from an image often has no source, so the way back stays for it | A read of each kept caller at each load |
| A change of Julia, for callers of the current world | For each caller, also code outside the cone and code with no source | A build of Julia, and new package files |
| A change of Julia, for callers of each world ("one version of a function in a process") | As above | It changes stock behaviour, also for the compiler, which runs in a world of its own. The owner chose the rule for the current world. |

## 4. The decisions

1. **The rule (the owner's choice).** The runtime, the JIT and the compile ahead of time compile
   only code that is valid in the world that they compile for. A caller of the current world
   that asks for an instance of a replaced method, or for ended code, gets the current code. A
   caller of an old world keeps the behaviour of stock.

   The next decisions are proposed by the assistant.
2. **The method in the place of a replaced method.** The insert of a method that replaces a
   method with an equal signature notes the pair in a table of the runtime: the replaced method
   and the new method. A query gives, for a method and a world, the method in its place in that
   world: the last method of the chain of replacements whose world range holds the world. For a
   method that no method replaced, or for a world before the replacement, it gives the method
   itself. The compiler reads the query through a `ccall`.
   *Rejected:* a lookup of the signature in the method table at each call. It is slower, and for
   a narrow signature with a `where` type this fork gives both methods (T1 of the plan of the
   doors). *Rejected:* a new field of a method. It changes the layout of a method in each image.
3. **The runtime.** At the start of `jl_compile_method_very_internal`, an instance of a method
   that another method replaced in the world of the call gives way to the instance of the method
   in its place, for the same types. The runtime compiles that instance and runs its code. The
   bit `METHOD_SIG_LATEST_WHICH` is a quick test: only a method without it needs the query.
4. **The JIT step and the compile ahead of time.** A callee of a direct call is not compiled when
   its code is ended in the world of the compile, or when its method is replaced in that world.
   The call then goes through the trampoline to the runtime, and decision 3 holds there. Code of
   a callee that is already compiled stays linked as now, and the jump at its old entry covers
   it.
5. **No cache for a call through the rule in this plan.** Each call through the rule pays the
   query and a lookup of the instance of the new method. Step J2 measures that cost for one
   call. Step J5 shows it in the times of the parts.
6. **What the stop keeps.** The rules of the list (T2 of the plan of the doors), the jump at each
   old entry, the jump at an old body that a load adds (`add_loaded_old_code!`), and the counts
   of old bodies (T1) stay. The forward (`write_forwards!`, `list_code_to_lead`,
   `needs_forward`), the test of decision 8 of the plan of the doors (`no_call_to_forward`), the
   code instances made valid again (`make_valid_again!` goes back into `keep!`), and the reason
   `stop_old_instance` go away. Decision 3 and decision 4 cover what they did.
7. **The branch.** The change goes on a new local branch `current-code` of our Julia, made from
   `read-trace` (`7affc5401f`), in the worktree `julia-current-code`. The tree
   `julia-compiler-server-1.14` does not change. Nothing is pushed: a push needs the owner's
   word.
8. **The tests of Julia.** The tests `worlds`, `precompile` and the tests of the compiler run on
   the new build. A new test in `test/worlds.jl` keeps a caller valid after a change of its
   callee, as the stop does, and checks that a call of the current world runs the new body, and
   that a call of an old world runs the old body.
9. **The depot.** The tree of holders runs with the new Julia in the depot of
   `projectured-julia-copy-parent`. The change of `Compiler/` gives a new system image, so the
   package files of that depot compile again for the new Julia. The records of the earlier runs
   stay the base of each comparison, and no run of the Julia `read-trace` is needed.

## 5. The steps

Each run of the tree is the run of the plan of the doors (`drive.py server` with
`config-platform-folders.json`, the store, only the reached parts, the level 1 of optimization,
the options `--infer-threads 16` and `--stop`), in one job of `bounded-run`, now with the Julia of
`current-code`. Each record goes into `holder-tree/record/equal-summary/`.

### J1 The change of Julia — done (2026-12-13)

1. ~~Make the branch and its worktree (decision 7).~~ Done: the worktree
   `/home/projectured/workspace/julia-current-code` with no checkout, the built tree of
   `julia-read-trace` copied into it (`rsync -a`, which keeps the times of the files), and the
   index filled with `git reset`.
2. ~~Write decision 2, decision 3 and decision 4, and the test of decision 8.~~ Done:
   - `src/gf.c`: the table `jl_replaced_methods` (key: the replaced method, value: the typemap
     entry of the method that replaces it), filled by `note_replacement` at the insert. The query
     `jl_method_in_place(m, world)` walks the chain and gives the newest method whose entry is
     valid in the world. A deletion of a method of the chain gives back the method before it. The
     rule at the start of `jl_compile_method_very_internal` (`get_instance_in_place`), and in
     `jl_invoke` (see the fact below). `src/gc-stock.c` marks the table as a root.
   - `Compiler/src/typeinfer.jl`: `method_in_place` and `ci_is_current`. `add_codeinsts_to_jit!`
     and `compile!` skip a callee that is not current; `compile!` also skips a method instance of
     a method that is not in place.
   - `Compiler/src/precompile.jl`: the list `requested` of S4a skips an instance of a method that
     is not in place. It infers a requested instance and stores the result in the image with no
     compile, so it would store an old body that is valid in the current world.
   - `test/worlds.jl`: 24 checks. With the Julia of `read-trace`, 5 of them fail: the kept callers
     and the call of the old instance give the old bodies.
3. ~~One build of Julia.~~ Done: 5 min 35 s, then 5 min 08 s, then 4 s for `gf.c` alone. The
   commit is `579d3af441` on `current-code` (local, not pushed).
4. ~~**The check:** the tests `worlds`, `precompile` and the tests of the compiler pass, with the
   counts of S4a as the base for the last two.~~ Done. Each test passes:

   | The tests | `read-trace` | `current-code` |
   | --- | --- | --- |
   | `worlds` | 211 pass | 235 pass: the 24 new checks |
   | `precompile` | 826 pass, 1 broken | 828 pass, 1 broken |
   | `Compiler` | 551,236 and 552,939 pass, 50 broken | 549,173 and 554,106 pass, 50 broken |

   The count of each test file is the same on the two builds, with two exceptions. The files
   `Compiler/tarjan` and `Compiler/datastructures` check random graphs, so their counts move from
   run to run: `tarjan` gave 541,857 and 543,013 checks on `read-trace`. This is also why S4a gave
   558,528. In `precompile`, one loop checks each cache file of the package `Test` in the bundled
   depot, and the copied tree holds those of `read-trace` and of the new builds. The static
   analysis of `gf.c` and `gc-stock.c` (`clang-sa`, `clang-sagc`, `clang-safety`, `clang-tidy`)
   gives no warning.

*Facts found in J1:*

- **The copy of a built tree keeps links to the old tree.** `usr/share/julia/Compiler`, `base`,
  `test`, `JuliaSyntax` and `JuliaLowering` are links by an absolute path. In the copy they
  pointed to `julia-read-trace`, so the first build made a system image with the compiler of
  `read-trace`. The links now point to `julia-current-code`. The links of the standard library
  point to `julia-compiler-server-1.14`, as in `read-trace`, and stay so.
- **The replacement does not end the code of the instances of the replaced method.** Decision 3
  took that the invalidation ends it. But `jl_method_table_invalidate` ends only the callers of
  those instances, so their own code stays valid with an open range of worlds (the test: worlds
  1045 to open; the probe of J2 shows it in each case). Stock code does not call it, because
  dispatch finds the new method. `_jl_invoke` runs valid machine code before
  `jl_compile_method_very_internal`. So in the test, after a call of an old world compiled that
  code, a call of the current world ran the old body. So `jl_invoke`, the entry of the
  trampoline, takes the compile path for an instance of a method that lacks
  `METHOD_SIG_LATEST_WHICH` and is not in place in the world of the call. A call through dispatch
  never names such an instance, so `jl_apply_generic` does not change. The JIT and the compile
  ahead of time skip such code by `ci_is_current`.

### J2 The probe of the old method instance with the new Julia — done (2026-12-13)

1. ~~A mode `julia` of `equal-summary/trace/old_instance_probe.jl`: the keep of the caller and the
   jump at each old entry, as the stop does, and no forward.~~ Done (`jump_old_code!`).
2. ~~Three new cases:~~ Done. The cases `copy` and `nospecialize` run in each mode, and the case
   `old world` uses the caller of the case `later`:
   - `copy`: the member's method is current, and its ended code with source holds a copy of a
     changed callee (the second form of D3).
   - `nospecialize`: the callee has a signature that is not concrete, as the members that
     stopped T4.
   - `old world`: a call of the caller in a world before the change.
3. **The check:**
   - In each case but `old world`, the kept caller returns the new body. A call of the runtime
     with the old method instance returns the new body too. This covers the cases `ran`,
     `dispatch`, `compiled`, `later`, `second`, `copy` and `nospecialize`.
   - In the case `old world`, the call returns the old body.

   *Done, each check passes.* In each case but `old world`, the kept caller returns 200, the
   new body, and a call of the runtime with each old method instance returns 100, the new body.
   The jumps cover `ran`, `compiled` and the instance of `dispatch` with machine code. The rule
   covers `later`, `copy`, `nospecialize` and the instance of `dispatch` with no machine code. In
   the case `old world`, the caller returns 2 and the runtime 1: the old bodies. The case
   `second` returns 2000 (the two new bodies), and a call of the runtime with the old method
   instance or with the member returns 1000.
4. **The result:** the time of one call through the rule, against a call of the new code. The
   call in the loop of the measure is not inlined, so it runs the machine code of the caller
   (the best of 5 runs of 1,000,000 calls):

   | The case | The kept caller | A new caller |
   | --- | --- | --- |
   | `later`: an instance of a replaced method, a concrete signature | 114.3 ns | 1.7 ns |
   | `copy`: ended code of a method that stays | 12.9 ns | 1.7 ns |
   | `nospecialize`: an instance of a replaced method, a signature that is not concrete | 142.7 ns | 5.6 ns |

   A call of an instance of a replaced method takes the compile path at each call: the query, a
   type intersection, the lookup of the new instance, and a call with boxed arguments. A call of
   ended code of a method that stays takes the quick path of `jl_invoke` to the new code, with
   boxed arguments.

### J3 The stop with the new Julia — done (2026-12-13)

1. ~~Change `stop.jl` as decision 6 says. `check_rules.jl` passes.~~ Done (commit `36f71bf`):
   the forward and its parts are removed, and `check_rules.jl` passes 17 of 17.
2. ~~One run with an empty store (`current-3`).~~ Done. The record is
   `holder-tree/record/equal-summary/current-3`.
3. **The check — each item holds:**
   - Each test part passes: 45 of 45 part runs end with `done`, and none is broken.
   - The stock check refuses no code: no holder writes `stop-refused.tsv`. `door-4` wrote three.
   - No part compiles an old body: `old_code_new` and `old_code_compiled` are 0 in each part.
     No load adds one: `file_old_code` and `stop_loaded_old_code` are 0 in each holder. In
     `door-2` both were 1 in W2, and `jump_at_loaded_code` was 1. Now it is 0.
   - No member fails the test of the summaries: `stop_failed` and `stop_ended_again` are 0 in
     each holder, and `stop_members_with_no_new_machine_code` is 0.
4. **The result:**
   - The counts of the stop are equal to those of `door-2` in each holder: the cone, the kept
     code (7,010 / 18,525 / 8,343 / 48,900 in B1 / B2 / W1 / W2), the list, the tested members.
   - Three counts differ. Only one of them comes from the change of Julia:

     | The count | `door-2` | `current-3` |
     | --- | --- | --- |
     | The code instances of the file of R | 153,952 | 153,951 |
     | `stop_cone_code` in B2 / W2 | 20,887 / 49,778 | 20,886 / 49,777 |
     | `jumps` in W2 | 265 | 264 |

     - The jump of W2 that is gone is the jump at the old body that the load added in `door-2`.
       Each run with the new Julia (`current-3`, `current-5a`, `current-5b`) writes 264 jumps in
       W2 and adds no old body.
     - The other two counts move between runs with the same Julia, so they are not an effect of
       the change. The file of R has 153,949 / 153,952 / 153,950 code instances in `door-1b` /
       `door-2` / `door-4` with the Julia of `read-trace`, and 153,951 / 153,968 / 153,952 in
       `current-3` / `current-4` / `current-5a` with the Julia of `current-code`. `stop_cone_code`
       in B2 / W2 is 20,886 / 49,777 in `stop-s6a`, `stop-s6b` and `current-3`, and 20,887 /
       49,778 in `door-1b`, `door-2`, `current-5a` and `current-5b`. The kept counts are equal in
       each of these runs.
     - *Corrected after the plan:* the first form of this item said that the file of R lost one
       code instance through the change of Julia, because `door-1b` and `door-2` have the same
       count. That compare took only two runs. The owner said "yes, make the probe" to a probe
       that reads the two files of R. The counts of the other runs above showed before the probe
       that there is no such code instance, so the probe did not run.
   - The edit to the last result, W0 / W1 / W2: 2.3 / 8.2 / 18.8 s (`door-2`: 2.3 / 8.1 / 19.1 s).
     The peak of the sum of Pss after the edit: 2,820 MB (`door-2`: 2,837 MB). The processor time
     after the edit: 42 s (`door-2`: 43 s).
   - The three worktrees are ready at 98.7 s (`door-2`: 59.5 s). The cause is the first run with
     the new system image: the first load of R takes 45.3 s in place of 6.5 s, because it compiles
     12 package images in 34 s and `CompilerServer` in 3 s again. After that load each step of the
     setup takes the same time as in `door-2`. The runs of J5 have no such cost.

### J4 The check of the kept code — done (2026-12-13)

1. ~~One run with `--check-stop` (`current-4`), as T5 of the plan of the doors: a child infers the
   whole cone again and compares each kept method instance with its old code.~~ Done. The record
   is `holder-tree/record/equal-summary/current-4`. Each of the 46 part runs ends with `done`.
2. **The check — it holds.** The differences are the same method instances as in the record
   `stop-s5a`, and no other:

   | | B1 | B2 | W1 | W2 |
   | --- | --- | --- | --- | --- |
   | Kept method instances | 7,010 | 18,496 | 8,343 | 48,754 |
   | With an old stored source, compared | 3,502 | 7,969 | 3,738 | 13,880 |
   | A different summary | 0 | 0 | 0 | 0 |
   | A different source | 0 | 1 | 0 | 12 |
   | Of them, also in `stop-s5a` | | 1 | | 12 |

   S5 read each of these 13 method instances, and found the cause in the stock compiler: the
   source depends on whether the code of a callee comes from the same inference run or from the
   cache. In W2 the check keeps 10 method instances less than `stop-s5a` (48,764), and compares 3
   sources less (13,883). The new Julia is not the cause: in the stop mode it keeps the same count
   as the old Julia (48,900 in `door-2` and in `current-3`). The rules of the doors took away 15
   kept method instances of W2 with the old Julia, from `door-1b` (48,915) to `door-2`.

### J5 The measure — done (2026-12-13)

1. ~~One run with an empty store (`current-5a`), and one run with the full store (`current-5b`).~~
   Done. The records are `holder-tree/record/equal-summary/current-5a` and `current-5b`. Each of
   the 46 part runs of each run ends with `done`. No load adds an old body, the stock check
   refuses no code, and no member fails the test of the summaries.
2. **The result:** the table of section 6 has the two columns. No condition of section 7 holds:
   the last result of each worktree comes at most 0.1 s later than in `door-2` (W1: 8.2 s against
   8.1 s), and earlier than with no stop.
   - The time of the parts of W2 after the change is 5.8 s, as in `door-2`. So the cost of a call
     through the rule (J2) does not show in the time of the parts.
   - The compiler child of W2 takes 11.3 and 11.4 s (`door-2`: 11.7 s).
   - The sum of Pss 2 s after the last worktree is ready: 1,066 and 1,009 MB (`stop-s6a`,
     `stop-s6b`: 1,002 to 1,015 MB).

### J6 The result goes into the study — done (2026-12-13)

1. ~~Write the change of Julia, the rules, the counts and the measure into
   `equal-summary/README.md`, and the options and the records into `holder-tree/README.md`.~~
   Done: `equal-summary/README.md` has a section "The change of Julia: a caller of the current
   world gets the current code", and its answer, its section of the rules, its open items and its
   sources say where each rule is. `holder-tree/README.md` has the two branches of Julia, a third
   column in the table of the stop, the run of the stop and of `check_rules.jl`, and the records
   `door-1a` to `current-5b`.
2. ~~Update the lines of the study and of `plan/pending/README.md` that say that the stop has no
   rule in the code, or that it needs no change of Julia.~~ Done: `one-server/README.md` (two
   places), `plan/pending/README.md`, and the header of `check_rules.jl`, which now names the
   Julia of `current-code`. With that Julia each of the 17 checks of `check_rules.jl` passes.
3. ~~Move this plan and the plan of the doors to `plan/done/`.~~ Done.

## 6. The measures and their bars

The numbers are those of the records (1 MB = 1,024 kB). The stock way is the bar in each
measure.

| The measure | The stock way | The tree with no stop (`stop-s2a`, `stop-s2b`) | The stop with the rules and the jumps (`door-2`) | The stop with the change of Julia, empty store (`current-5a`) | The same, full store (`current-5b`) |
| --- | --- | --- | --- | --- | --- |
| The edit to the last result, W0 / W1 / W2 | 56.4 / 26.1 / 113.9 s | 1.9 / 17.4 to 17.6 / 35.4 to 35.5 s | 2.3 / 8.1 / 19.1 s | 2.2 / 8.2 / 18.3 s | 2.2 / 8.1 / 18.5 s |
| The three worktrees are ready, empty store and full store | 284.6 s | 86.8 and 12.5 s | 59.5 s, empty store | 58.5 s | 13.5 s |
| The peak of the sum of Pss after the edit | 12,033 MB | 5,613 to 5,889 MB | 2,837 MB | 2,812 MB | 2,974 MB |
| The processor time after the edit | 301 s | 195 to 199 s | 43 s | 40 s | 41 s |

What the change can change:

- A kept caller that calls an instance of a replaced method goes through the trampoline and the
  query at each call. Step J2 gives the cost of one call.
- The compiler child does not compile an old body into its file, so its exit compiles less.
- The way back runs only for the causes of the jumps: an entry that takes no jump and a write
  that fails.

## 7. What can stop the work

When one of these is true, the work stops at that step, and the report says what was found. The
plan gets no new step for a way around it.

- In J1, a test of Julia fails, and the cause is the change.
- In J2, a case runs the old body with the new Julia, or the case `old world` runs the new body.
- In J3, a part compiles an old body, a load adds one, or the stock check refuses code.
- In J5, the last result of a worktree comes later than in `door-2` by more than 10 %, or later
  than with no stop.

## 8. Not in this plan

- A proof that the kept code is correct. Three places of the audit stay "not sure" with no rule:
  the form of the call with type parameters, the passes of LLVM that were not read, and the
  equality of two refined results.
- The rule for callers of each world.
- A cache for a call through the rule (decision 5).
- A push of a branch, a change of the tree `julia-compiler-server-1.14`, and the code of the
  product in `src/` of this repository.
