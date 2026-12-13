# The three places that are not sure get a check or a read

> **Status (2026-12-13): done.** The owner said "yes, implement the plan". Each step K1 to K6 is
> done, and no stop condition of section 7 was true. N3 and N5 have a check in the stop, and N4
> has a read and a probe. The proof that the kept code is correct stays open (section 8).
>
> The owner said "yes, the three places of the proof first" to the question "Which do you want
> next: the three places of the proof, or the exit of the compiler child?". The owner said "yes,
> I agree with your recommendation" to the question "What must "closed" mean for a place: a
> check in the code of the stop at each load, or a read of the source that shows the place is
> safe?", with the recommendation "a check in the code where the stored data allow it (N3 and
> N5), and for N4 a read of the public LLVM source of the exact version, with a probe of the
> jump". The other decisions of section 3 are proposals of the assistant.

## 1. What this plan does, and why

- **The goal** is the goal of the session: a more efficient use of the resources and a shorter
  development cycle, with a tree of holders that beats the stock way in each measure. The owner
  said "correctness is important". The stop of a change at an equal summary gives the gain, so
  the kept code must be correct.
- **The problem.** The audit of each place that reads a callee
  (`documentation/study/one-server/equal-summary/README.md`, "The audit") found five doors and
  five places that are not sure. Each door has a rule now, and two places (N1, N2) have one. Three
  places have no rule. At each of them, a kept caller can depend on more of its callee than the
  stop compares:
  - **N3, the form of the call.** A jump sends a call from the old entry to the new entry. That
    is correct only when both entries take their arguments in the same form. The stop compares
    one flag of the form.
  - **N4, the work of LLVM.** A pass of LLVM can change how a function takes its arguments when
    it sees each call of the function. Then the jump would send a call in the old form to an
    entry in another form. The source of LLVM was not read.
  - **N5, the equality of two refined results.** The test calls two stored results equal when
    each one is contained in the other, as two lattice elements. Two such results can be two
    different objects, and a caller can make different code from them.
- **What the plan does.** N3 and N5 get a check in the stop, from the stored data, at each load.
  N4 gets a read of the source of LLVM 23.1.4 of the fork of Julia and of the JIT path of Julia,
  and a probe that shows the functions of code instances after the passes.
- **This plan gives no proof.** The places that the audit did not read stay open (section 8).

## 2. The facts

**N3: the form of a direct call** (`src/codegen.cpp` of `julia-current-code`). A caller that
calls the code instance of a callee directly takes these inputs (`emit_invoke`, lines 6240-6266):

- When the pointer of the call of the callee is `jl_fptr_const_return`, the caller holds the
  constant and makes no call. The test of the summaries compares the constant.
- `needsparams` (`uses_specsig`, lines 3388-3400) comes from the signature of the method and the
  type parameters of the method instance. When it is true, the call goes through `jl_invoke`
  with the method instance (lines 6250-6254). The change of Julia of `current-code` covers that
  call.
- Else the form comes from the ABI of the code instance (`get_ci_abi`: the types of the method
  instance, or the signature of an `ABIOverride`), from the result type, and from the choice of a
  specialized signature (lines 3346-3386, 8934).

The stop compares the result type, and the flag `JL_CI_FLAGS_SPECPTR_SPECIALIZED` (bit 0x1 of
`flags`) in `write_jumps!` (`jump_other_form`) and in `test_summaries!` (`call_form`). It does not
compare the kind of the pointer of the call, `needsparams`, or the ABI.

The probe `equal-summary/trace/call_form_probe.jl` (output in
`holder-tree/record/equal-summary/call-form`) shows a change that keeps the signature and changes
the form:

```julia
f(x::Vector) = ...                 # no type parameter
f(x::Vector{T}) where {T} = ...    # an equal signature as a type: it replaces the first method
```

- For the method instance `Tuple{typeof(f), Vector}`, the old code has a specialized entry
  (flags 27). The new method needs its type parameter at run time there, so its entry takes
  another form, and the flag differs. The stop writes no jump.
- With a boxed result and four arguments that need a box (the case `h`), the old entry takes the
  form `args` and the flag is clear (flags 26). The new instance for the same types needs its
  type parameter (`sparams=svec(svec(T, true))`). Julia does not compile it ahead of time
  (`precompile` answers `false`), and inference gives it no entry. So the stop finds no new
  machine code, and the test ends the kept callers (`no_new_machine_code`). The case is covered
  only because no code for it exists.

**N5: the test of the refined result** (`stop.jl`, `has_equal_refined_result`). It compares
`cached_return_type` of the old and the new code instance with `is_lattice_equal`. The stored
refined result (`rettype_const`) is a constant, the fields of a `PartialStruct`, an
`InterConditional` or a `PartialOpaque`. The count of each kind in the sample is not known.

**N4: the passes of LLVM.**

- The LLVM of the tree is 23.1.4, from the branch `julia-23.1.4-1` of the fork of Julia
  (`deps/llvm.version`). The tree holds only the built libraries. The source is public.
- The module passes of `src/pipeline.cpp` that see more than one function:
  `ForceFunctionAttrsPass` (line 339), `ConstantMergePass`, `GlobalOptPass` (lines 361 and 417;
  the first runs at the level of optimization 1 and above, so in each compiler child of the
  tree), `StripDeadPrototypesPass` (line 394), `GlobalDCEPass`, `AlwaysInlinerPass` (line 657),
  and the call-graph passes of a plugin (lines 377-390).
- In a package file, each function that the module defines gets internal linkage
  (`aotcompile.cpp:935`). The table of function addresses `jl_fvars` goes into the module at
  line 2390, before the passes run (lines 2476 and 2572). Each code instance with machine code
  puts its entries into that table (lines 1392-1404). So each entry that the stop can jump from
  or to has its address taken when the passes run. What `GlobalOptPass` does with such a function
  needs the source of LLVM.
- The JIT path of Julia (`jitlayers.cpp`) was not read for this: the linkage of the function of a
  code instance in a module of the JIT, and the batch of code instances in one module.
- The back end reads the options of `JULIA_LLVM_ARGS` (`codegen.cpp:11437`). Which of its
  options work across functions (for example the allocation of registers across functions) was
  not read.

## 3. The decisions

1. **What "closed" means (the owner's answer).** N3 and N5 get a check in the code of the stop,
   at each load. N4 gets a read of the public source of LLVM of the exact version, and a probe.

   The next decisions are proposed by the assistant.
2. **The check of N3: the whole form of the entry.** One function `find_form_difference(old,
   new)` compares the inputs of section 2: the kind of the pointer of the call (`args`,
   `sparam`, `specsig`, `const`, interpreted, none), the flag of a specialized entry,
   `needsparams` as `uses_specsig` computes it, and the ABI (an `ABIOverride` or the types of the
   method instance). `write_jumps!` writes no jump when it gives a difference
   (`jump_other_form`), and `test_summaries!` fails the member with the reason `call_form`. The
   kept callers of the member then end again, as for each failed member now.
   *Rejected:* a compare of the prototypes of LLVM. The stored data hold no prototype.
3. **The check of N5: the refined result as an object.** `has_equal_refined_result` compares the
   two stored results as two trees of objects: the same type, and each field equal by the same
   rule, with `===` at the leaves. A count keeps the members that the lattice compare accepts and
   the object compare refuses (`stop_failed_refined_object`), so the cost of the check shows.
   *Rejected:* a proof that each operation of the lattice gives equal results for two equal
   elements. That is a read of the compiler, not a check.
4. **The check of the rules.** `holder-tree/check_rules.jl` gets a case for each check: the
   method `h` of the probe for N3, and two refined results that are equal as lattice elements
   and not as objects for N5. If the lattice has no such pair, the case checks that the compare
   refuses two objects whose fields differ.
5. **The read of N4.** The files of the branch `julia-23.1.4-1` of `JuliaLang/llvm-project` that
   the read needs are fetched into a folder of `/var/tmp`, and the folder is deleted at the end.
   The request names only the public repository and the files. The read covers each module pass
   of section 2 and the options of the back end that work across functions. It also covers the
   JIT path of Julia: the linkage of the function of a code instance in a module of the JIT, and
   whether its address is taken before the passes. The result is a table: each pass, what it can
   change at a function of a code instance, and whether that changes the entry.
6. **The probe of N4.** The probe compiles a caller and a callee in one module, in the best case
   for a change of the form: the callee has only direct calls. It does this for a package file at
   the levels of optimization 1 and 2, and for the JIT. It prints the module after
   `GlobalOptPass` (`JULIA_LLVM_ARGS`), and checks that the function of each code instance keeps
   its calling convention and its type.
7. **The runs.** Each run of the tree is the run of J3 of the plan of the change of Julia
   (`plan/done/a-caller-of-the-current-world-gets-the-current-code.md`), with the Julia of
   `current-code`, in one job of `bounded-run`. Each record goes into
   `holder-tree/record/equal-summary/`.

## 4. The words

- **The form of an entry**: how the machine code of a function takes its arguments and gives
  its result.
- **A refined result**: the constant, the partial struct or the condition that the compiler
  stores with the result type of a code instance.

## 5. The steps

### K1 The check of N5 — done (2026-12-13)

1. ~~Write decision 3 in `stop.jl`, with the count.~~ Done: `has_same_refined_result` and
   `is_same_object_tree`. A node of the tree is a `PartialStruct`, `InterConditional`,
   `InterMustAlias`, `PartialOpaque`, `PartialTask` or a vector; a `Const` and each other object is
   a leaf, compared with `===`. `find_summary_difference` gives the reason `refined_object` when
   the lattice compare accepts and the object compare refuses. `test_summaries!` counts the kind of
   each stored refined result of the old code of a tested member (`stop_refined_constant`,
   `stop_refined_partial_struct`, `stop_refined_condition`, `stop_refined_other`). The check of
   `--check-stop` uses the same test.
2. ~~Add the case of decision 4 for N5 to `check_rules.jl`.~~ Done, and each of its 6 checks
   passes, with the 17 checks before.

*Facts found in K1* (a run of the new Julia on hand-made lattice elements):

- `Const(nothing)` and `Nothing` are equal as lattice elements, and so are `Const(())` and
  `Tuple{}`. A stored refined result can hold such a pair only in a field of a partial struct:
  for the result itself, one code instance has `rettype_const` and the other has none, which the
  test already refuses (`const_defined`).
- Two copies of the type `Vector{T} where T` are equal as lattice elements and not `===`. The
  object compare refuses them. The run of K3 shows whether that costs.
- Two inference runs of an equal body `(1, x)` store two partial structs in two vectors, and the
  object compare accepts them.

### K2 The check of N3 — done (2026-12-13)

1. ~~Write decision 2 in `stop.jl`, for `write_jumps!` and `test_summaries!`.~~ Done:
   `find_form_difference` compares four things of the old and the new code instance, in this
   order: the flag `SPECPTR_SPECIALIZED` (`call_form_flag`), the kind of the entry
   (`get_entry_form`: none, constant, args, type parameters, interpreted or specialized;
   `call_form_entry`), the need of the type parameters at run time (`needs_type_parameters`, the
   rule of `uses_specsig` in `codegen.cpp`; `call_form_type_parameters`), and the types of the
   arguments (`get_call_types`, the `abi` of an ABI override or the `specTypes`;
   `call_form_types`). `test_summaries!` refuses a member with the reason
   `stop_failed_call_form_*`, and `write_jumps!` writes no jump and counts `jump_other_form`.
2. ~~Add the case of decision 4 for N3 to `check_rules.jl`.~~ Done, and each of its 7 checks
   passes, with the 23 checks before.

*Facts found in K2* (the case in `check_rules.jl`, with the new Julia):

- The old method `form_args(x::Vector, a, b, c)` with a boxed result and four arguments that need
  a box has the entry `args` and flags 26 (no `SPECPTR_SPECIALIZED`). The new method with
  `x::Vector{T} where {T}` gives for the old types a method instance with
  `sparam_vals = svec(svec(T, true))`. That instance needs the type parameters at run time.
- The code of inference for the new instance has no entry yet (`none`), and the compare refuses
  it with `call_form_entry`. A call through `invoke` for the old types compiles no code instance
  that the stop can find (`find_valid_code` gives `nothing`). So the case shows the refusal on
  the code of inference, and the reason `call_form_type_parameters` stays a second guard for code
  that has an entry.
- Two code instances of `form_same(x::Int)` with an equal body have the entry `specialized` and
  the same form, so the compare accepts them.

### K3 One run of the tree with the two checks (`proof-3`) — done (2026-12-13)

1. ~~One run with an empty store, as in J3.~~ Done: record `holder-tree/record/equal-summary/proof-3`.
2. ~~**The check:**~~ Each of the 46 test parts ends `done` with 0 `Fail` and 0 `Error`. No part
   makes or compiles an old body, and no load adds one. No holder writes `stop-refused.tsv`.
3. **The result:**

   | holder | tested members | stored refined results of their old code: constant / partial struct / condition / other | members that a new check fails | kept method instances, `current-5a` | kept method instances, `proof-3` |
   | --- | --- | --- | --- | --- | --- |
   | B1 | 6 | 3 / 0 / 0 / 0 | 0 | 7,010 of 7,010 | 7,010 of 7,010 |
   | B2 | 2,262 | 2,157 / 37 / 3 / 0 | 0 | 18,525 of 20,784 | 18,525 of 20,784 |
   | W1 | 71 | 0 / 0 / 0 / 0 | 0 | 8,343 of 8,379 | 8,343 of 8,379 |
   | W2 | 766 | 169 / 140 / 2 / 0 | 0 | 48,900 of 49,355 | 48,900 of 49,355 |

   `jump_other_form` is 0 in each holder. The edit to the last result is 2.3 / 8.2 / 18.5 s for
   W0 / W1 / W2 (`current-5a`: 2.2 / 8.2 / 18.3 s). The peak of the sum of Pss after the edit is
   2,813 MB (`current-5a`: 2,812 MB), and the processor time after the edit is 42 s (40 s).

*Facts found in K3:*

- The object compare accepts each of the 177 stored partial structs that the lattice compare
  accepts. So in this sample, no pair of results is equal as lattice elements and different as
  objects.
- No old and new code instance of a tested member differ in the form of the entry. The case of
  K2 (a new method with a type parameter for an old signature) does not occur in the sample.
- No stop condition of K3 is true.

### K4 The read of N4 — done (2026-12-13)

1. ~~Fetch the files of decision 5, and read them and the JIT path of Julia.~~ Done: eleven
   files of the branch `julia-23.1.4-1` (the six passes, `TargetPassConfig.cpp`,
   `TargetOptions.h`, `X86TargetMachine.cpp`, `X86TargetMachine.h`, `X86ISelLowering.cpp`) in
   `/var/tmp/llvm-read-k4`.
2. ~~**The result:** the table of decision 5 in the study.~~ Done: `equal-summary/README.md`,
   "The read of N4: the passes and the entry of a code instance".

*Facts found in K4:*

- No pass and no option of the tree changes the calling convention or the type of an entry.
  `GlobalOptPass` is the only pass that can change a calling convention. It needs local linkage,
  an exact definition, the C convention or `X86_ThisCall`, no `musttail` call, and no taken
  address. An entry of a code instance fails three of these: it has `swiftcc` (`gcstack_arg = 1`),
  its address is in `jl_fvars` in an image, and it is external in the JIT.
- The options that work across functions in the back end (IPRA, the machine outliner) are off on
  x86, and Julia sets neither.
- Two inputs can change this: an option in `JULIA_LLVM_ARGS`, and `gcstack_arg = 0`. The stop
  does not compare them. The runs of the tree set neither.
- The JIT path of Julia: the entries are external, a module holds a batch of code instances, and
  a call to another module goes to the address of the entry or to a trampoline through
  `jl_invoke`.
- The copy of the function of an atomic modify (`emit_always_inline`) is a private function in
  the module of the caller, and no pass inlines it. The audit already has it as the class "trace:
  copy", so the stop ends such a caller again. It is no new place.
- No stop condition of K4 is true.

### K5 The probe of N4 — done (2026-12-13)

1. ~~Write the probe of decision 6 in `equal-summary/trace/`, and run it.~~ Done:
   `equal-summary/trace/pass_probe/` (the package `PassProbe` and the driver `pass_probe.jl`),
   output in `holder-tree/record/equal-summary/pass-probe/output.txt`.
2. ~~**The check:**~~ The function of each code instance keeps its calling convention and its
   type after each run of `GlobalOptPass`, in each way:

   | The way | runs of `GlobalOptPass` | definitions compared | heads that changed | entries that a run deleted | runs that see a local entry / of them with a table of addresses |
   | --- | --- | --- | --- | --- | --- |
   | JIT | 16 | 44 | 0 | 0 | 0 / 0 |
   | package file, `-O1` | 30 | 83 | 0 | 0 | 2 / 2 |
   | package file, `-O2` | 30 | 83 | 0 | 0 | 2 / 2 |

*Facts found in K5:*

- The JIT keeps an object cache in the depot (`~/.julia/cache/v1.14/objcache-lmdb1`,
  `objcache.h:22-27`). When it has the object of a module, it runs no pass
  (`jitlayers.cpp:1171`). The first run of the probe filled it, and the next run of the JIT way
  printed no module. So the probe sets `JULIA_OBJCACHE=0` (decision proposed by the assistant).
- The specialized entries (`julia_`) have `swiftcc`. The wrappers (`jfptr_`) and the entries of
  the form `args` (`japi1_`) have the C convention, so for them only the taken address and the
  linkage stop `GlobalOptPass`.
- In the package file, the two runs that see local entries both run on the module `text`. The
  first sees `jl_fvars`, and the second sees the table of its partition, `jl_fvar_ptrs_0`. Each
  table holds each entry. In the JIT, each entry is external.
- In the JIT, the helper of the atomic modify calls the entry of `add_twice` through a
  declaration. A callee with `@noinline` has no stored source that codegen can copy
  (`jl_get_method_ir`), so this probe makes no copy.
- No stop condition of K5 is true.

### K6 The result goes into the study — done (2026-12-13)

1. ~~Write the two checks, the counts, the read and the probe into `equal-summary/README.md`, and
   the record into `holder-tree/README.md`.~~ Done: `equal-summary/README.md`, "The checks of N3
   and N5, and the read of N4", with a bullet in "The answer"; `holder-tree/README.md`, the
   records `proof-3`, `call-form` and `pass-probe`.
2. ~~Update the list of the places that are not sure, and the lines of the study and of
   `plan/pending/README.md` that say that N3, N4 and N5 have no rule.~~ Done, also in
   `one-server/README.md`.
3. ~~Delete the folder of the source of LLVM, and move this plan to `plan/done/`.~~ Done.

## 6. The measures and their bars

The numbers are those of the records (1 MB = 1,024 kB). The stock way is the bar in each
measure.

| The measure | The stock way | The stop with the change of Julia (`current-5a`, empty store) |
| --- | --- | --- |
| The edit to the last result, W0 / W1 / W2 | 56.4 / 26.1 / 113.9 s | 2.2 / 8.2 / 18.3 s |
| The three worktrees are ready | 284.6 s | 58.5 s |
| The peak of the sum of Pss after the edit | 12,033 MB | 2,812 MB |
| The processor time after the edit | 301 s | 40 s |

## 7. What can stop the work

When one of these is true, the work stops at that step, and the report says what was found. The
plan gets no new step for a way around it.

- In K1 or K2, a check of `check_rules.jl` fails, and the cause is not in the new code.
- In K3, a test part fails, or a new check takes away more than 10 % of the kept method
  instances of a holder, or the last result of a worktree comes more than 10 % later than in
  `current-5a`.
- In K4, the read shows a pass or an option that can change the entry of the function of a code
  instance. Then the way on needs a decision of the owner.
- In K5, the function of a code instance has another calling convention or another type after
  the passes.

## 8. Not in this plan

- A proof that the kept code is correct.
- The places that the audit did not read, apart from the passes of N4 and the JIT path:
  `emit_specsig_to_specsig` and `gen_invoke_wrapper`, the generator path of `JuliaLowering`, the
  check of the code instances at the load of an image, the interpreter, `EscapeAnalysis.jl`, and
  the tfuncs apart from `return_type`.
- `MultiVersioningPass`: an image for more than one processor target.
- The equality of two values of `analysis_results` other than the escape facts.
- A push of a branch, a change of the tree `julia-compiler-server-1.14`, and the code of the
  product in `src/` of this repository.
