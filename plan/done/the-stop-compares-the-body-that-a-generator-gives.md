# The stop compares the body that a generator gives

> **Status (2026-12-14): done.** The owner said "yes, implement the plan". The work stopped at
> E4 by section 7: one field of the body, `has_image_globalref`, holds whether the module of a
> global is in an image, and it is `false` in the process that compiled the package file and
> `true` in the process that loads it. The owner then said "yes, leave it out and continue the
> plan" (decision 4). E4 to E8 are done: each check holds, and each bar of section 6 holds.
>
> The owner said "yes, write the plan for the exact form" to the question "Do you want me to
> write a plan for the exact form of the second part of the rule of D6, or do you accept the
> later result of W1 and I finish step C9 with the rules as they are?".

## 1. What this plan does, and why

The goals of the session, in the words of the owner: "more efficient use of resources and
shortening the development cycle" (2026-12-10), "we need to beat the stock method in every
measure" (2026-12-12), and "correctness is important" (2026-12-13). This plan keeps the third
goal and gets back a bar of the first two.

- **The problem.** The plan `the-stop-closes-each-door-that-the-read-found.md` stopped at its
  step C8. With its rules, the last result of W1 comes 10.9 s and 10.7 s after the edit. Before
  the rules it came after 8.2 s and 8.1 s. The bar is 10 % more, and W1 is 33 % and 32 % later.
- **The cause.** The rule of D6 has two parts. Part a puts each generated method instance of the
  cone into the list. Part b puts each member into the list whose code holds a copy of generated
  code. No part knows whether the generator gives another body after the change. So each such
  member gets new code. In W1, one of them is the test function `test_roster_table()`, with
  384,126 bytes of machine code.
- **The members of part b hold code of three generators of `Base`.** They are
  `Base.structdiff`, `ntuple` with a `Val`, and `merge` of two named tuples. No change of the
  tree changes them, so each of these members gets new code with no need.
- **This plan gives the rule its exact form.** The compiler stores what each run of a generator
  gave, in the trace of the code instance that holds it. After a change, the stop runs the
  generator again and compares. A member goes into the list only when the generator gives
  another body. One rule takes the place of part a and part b.
- **This plan finishes the earlier plan.** Its steps E7 and E8 are the measure (C8) and the text
  of the study (C9) of the earlier plan.

## 2. The facts

The line numbers are those of the tree `julia-atomic-copies` (`54856e2c7e`).

### Where an inference gets a generated body

- **One function runs the generator:** `get_staged(mi, world)`
  (`Compiler/src/utilities.jl:83-92`). It gives `nothing` when the generator can not run for the
  types of the method instance, and when the generator throws.
- **Place 1, each frame.** `InferenceState(result, cache_mode, interp)`
  (`Compiler/src/inferencestate.jl:691-698`) calls `retrieve_code_info`
  (`utilities.jl:110-121`), which calls `get_staged` for a method with a generator. This is the
  frame for the types of a call, and each frame with constant arguments. When `get_staged` gives
  `nothing`, the frame takes the stored source of the method: the other branch of
  `if @generated`.
- **Place 2, the limit of a recursion.** `method_for_inference_heuristics`
  (`Compiler/src/abstractinterpretation.jl:856-869`) runs the generator of a callee in the frame
  of the caller. It reads one field of the body: the method for the limit of a recursion. The
  walk of the frames above a call uses it (`abstractinterpretation.jl:702`, `808-816`). It runs
  only for a generator that is not a `Core.GeneratedFunctionStub`.
- **Place 3, a module with inference off.** `typeinf_ext` gives the body to the code instance
  with no inference (`Compiler/src/typeinfer.jl:1955-1967`). Such a code instance has no trace,
  so the stop puts it into the list.
- `OptimizationState(mi, interp)` (`Compiler/src/optimize.jl:255-260`) also calls
  `retrieve_code_info`. Only tests call it.
- The interpreter and `code_lowered` call the runtime function directly (`src/interpreter.c:902`,
  `base/reflection.jl:34`). They make no code instance that the stop keeps.

### What a run of a generator reads

- The runtime function is `jl_code_for_staged` (`src/method.c:771-900`). It runs the generator
  in the world of the definition of the method (line 805). It gives the world of the inference
  to the generator as its first argument (`jl_call_staged`, lines 717-741).
- The stub of `@generated` in `Base`, `Core.GeneratedFunctionStub`, lowers the result with
  `jl_lower` in the last world (`base/expr.jl:1845-1890`). The stub of `JuliaLowering`,
  `Base.SyntaxGeneratedFunctionStub`, expands the macros of the result in the world of the
  inference (`JuliaLowering/src/runtime.jl:241-304`). Each stub stores the bindings of the body
  as edges.
- The runtime keeps a body for the interpreter, for a `Core.CachedGenerator`, and for a body
  with an opaque closure (`method.c:773-782`, `822-860`). A kept body serves each later call
  while its worlds hold. In each other case, each call of `get_staged` runs the generator again.
- A small script gave the type of four generators. The three methods of `Base` have a
  `Core.GeneratedFunctionStub`. A `@generated` method of a script has a
  `Base.SyntaxGeneratedFunctionStub`, so place 2 runs for each caller of such a method. The
  field for the limit of a recursion is `nothing` in a body from the stub.

### The trace

- `ReadTrace` has two fields, `copies` and `values` (`Compiler/src/types.jl:246-249`).
- A frame writes an entry `CalleeRead(callee, kind)` into its internal edge stream
  (`Compiler/src/stmtinfo.jl:227-267`). `materialize_inference_edges` leaves these entries out
  of the edges (`stmtinfo.jl:142-160`). `compute_read_trace` collects them at the end of the
  frame (`stmtinfo.jl:274-318`, `typeinfer.jl:116-118`).
- A frame with constant arguments has no code instance. The caller holds its result through a
  `LocalInferenceProof`, whose edges keep the entries of that frame. `collect_callee_reads!`
  walks these proofs, so the entries reach the trace of the code instance that holds the result.
- Three functions make a trace from another: `add_read_trace!`, `add_copy_reads!` and
  `replace_read_trace` (`stmtinfo.jl:331-395`).
- A caller that takes the stored code of a generated method instance gets a copy entry with that
  method instance. The rule of the copy of the stop covers it: when the instance is in the list,
  each holder of a copy goes into the list.

### What stock does, which the stop must equal

- Stock infers a method instance again when an edge ended its code. Each frame of a generated
  method in that inference calls `get_staged` in the new world.
- Stock does not end the code of a generated method instance when only a macro of its body
  changes: no edge names the macro. That code stays valid in stock, and it stays in the stop.
- So the question for a member of the cone is exact: does a new inference of this member get
  from `get_staged` what the old inference got?

### Two measures of a small script

- **Two runs in one world give the same body.** For `Base.structdiff`, `merge`, `ntuple` with a
  `Val`, and a body with a loop and a macro, each field of the two `CodeInfo` objects is the
  same, part by part. A body with a quoted expression that the generator puts in as a value is
  not the same: each run makes a new expression object.
- **A run is fast.** For 200 instances of `Base.structdiff` that no run made before, the median
  of a call of `get_staged` is 0.016 ms, the largest is 0.197 ms, and the sum is 3.6 ms.

### The counts of the earlier plan

- Part b puts 23 / 50 / 2 / 64 members into the list of B1 / B2 / W1 / W2 (`close-8a`), and
  their holders of a copy follow them. Part a puts 1 member into the list of W2.
- The generators of part b, as the count of the members in B1 / B2 / W1 / W2: `Base.structdiff`
  7 / 38 / 1 / 44, `ntuple` with a `Val` 13 / 8 / 0 / 18, `merge` 3 / 4 / 1 / 2.
- The system image of `atomic-copies` has 178,096,728 bytes (`usr/lib/julia/sys.so`).

## 3. The alternatives

| Alternative | Correct? | Cost |
| --- | --- | --- |
| A. Keep part a and part b | Yes. It takes more than needed | W1 comes 2.6 to 2.7 s later, and the bar does not hold |
| B. The trace holds what each run of a generator gave. The stop runs the generator again and compares | Yes, exact: the stop calls the function that a new inference calls, for the same method instance, in the same world | a change of the compiler, new package files, the stored bodies |
| C. The trace holds a hash of the body | No: two different bodies can have one hash | smaller files than B |
| D. No change of Julia: the stop runs the generator in the world before the change and in the world after it | No. The kept code holds the body of the world of its inference. That world can be before an earlier change of a macro, and for code of a file it is a world of another process | none |
| E. The lowering stores each macro that it expands as an edge | Only for the two stubs. A generator of another type gets the world and can read other state with it | a change of both stubs and of the form of the edges |
| F. A list of the generators that are known as safe | No: it is a rule that guesses | none |

## 4. The decisions

1. **The rule of D6 gets its exact form (the owner's yes).**

   The next decisions are proposed by the assistant.
2. **The compiler writes an entry for each read of a generated body.** The entry is a new type
   of the internal edge stream, `GeneratedRead(instance, kind, value)`, beside `CalleeRead`.
   - *Kind `READ_BODY`, at place 1.* The frame writes the entry into its own stream. `value` is
     a copy of what `get_staged` gave, made before the inference changes it. It is `nothing`
     when `get_staged` gave `nothing`.
   - *Kind `READ_LIMIT_METHOD`, at place 2.* The entry goes into the stream of the frame that
     makes the call. `value` is the method that the body names for the limit of a recursion, or
     `nothing`. The caller read only this field, so the entry holds only this field.
   - `ReadTrace` gets a third field, `generated`, with the entries. `compute_read_trace`
     collects them, also through each local proof. `materialize_inference_edges` leaves them out
     of the edges. The three functions that make a trace from another keep the field.
   - A code instance of place 3 has no trace, as today.
   - *Why the body and not a hash:* alternative C is not exact.
   - *Why a second kind:* a caller of a `@generated` method of a package gets an entry at
     place 2 for each such callee. With the whole body there, each such caller stores a body
     that it did not read.
3. **One rule of the stop takes the place of part a and part b.** For each entry in the trace
   of a code instance of a member of the cone:
   - The stop calls `Base.Compiler.get_staged(instance, world)`, with the world after the
     change. It calls it once for each method instance in one stop.
   - For `READ_BODY`: when the result is not the same as `value`, the member goes into the list.
     The count is `stop_generator_body`.
   - For `READ_LIMIT_METHOD`: when the field of the result is not `value`, the member goes into
     the list. The count is `stop_generator_limit`.
   - A member whose method has a generator, and whose trace has no `READ_BODY` entry for its own
     method instance, goes into the list. The count is `stop_generator`. It must be 0 for code
     that the new compiler made (step E5).
   - The count `stop_generator_copy` and its rule go away. The rule of the copy stays as it is.
   - Two more counts are `stop_generator_runs`, the calls of `get_staged`, and
     `stop_generator_us`, their time.
   - The notes of the stop name each member of the three rules with the method instance of the
     entry.
4. **The compare is part by part, and a doubt gives "not the same".**
   - Two `CodeInfo` objects are the same when each field is the same.
   - A field that is a vector is the same when each element is the same. A statement that is an
     `Expr` is the same when its head and each argument are the same. A `DebugInfo` is the same
     when each field is the same.
   - Each other value is the same only when it is the same object or an equal value with no
     identity (`===`). So a different array with equal elements is not the same.
   - One exception: the expression under `:copyast` compares part by part. The runtime copies
     it at each run, so no code sees its identity.
   - `nothing` is the same only as `nothing`.
   - **The compare leaves out the field `has_image_globalref` (the owner's yes, 2026-12-14,
     after the stop at E4).** The field holds whether the module of a global of a statement is
     in an image in the process of the run. The compare compares those statements by `===`, so
     the field can differ only by the state of the modules in the process.
   - *Rejected:* `==` and `isequal`. They take two different arrays with equal elements as the
     same, and code can change one of them.
5. **The compiler child and the holder each compute the rule.** Both run the generators, in the
   same state of the world. Step E5 checks that the counts of the child and of the holder are
   the same in each holder.
6. **The branch of Julia.** The change goes on a new local branch `generated-bodies`, made from
   `atomic-copies` (`54856e2c7e`), in the worktree `julia-generated-bodies`. The built tree of
   `julia-atomic-copies` is copied into it, with the links of `usr/share/julia` set to the new
   tree. No other tree of Julia changes. Nothing is pushed: a push needs the owner's word.
7. **The tests of Julia.** The tests `Compiler`, `precompile`, `worlds` and `atomics` run on the
   new build. Five new checks:
   - In `Compiler/test/inference.jl`: the trace of a generated method instance has its
     `READ_BODY` entry, and the body is the same as a new run.
   - The trace of a caller with a frame with constant arguments of a generated callee has the
     entry of that callee.
   - A method instance of a method with `if @generated`, whose generator can not run, has an
     entry with `nothing`.
   - The trace of a caller of a `@generated` method with the stub of `JuliaLowering` has a
     `READ_LIMIT_METHOD` entry.
   - In `test/precompile.jl`: after the load of a package file, the body of an entry is the same
     as a new run.
8. **The probe gets two cases.** `trace/generator_stop_probe` has the case "the macro changes"
   today. The new cases, each with both stubs:
   - *Only the callee changes.* The macro stays. Stock gives `made(1) = 1` and
     `call_constant(2) = 3`. With the new rule, `made` and `call_constant` are kept.
   - *A function that the generator calls changes.* The generator runs in the world of the
     definition, so the body stays. The case checks this fact of section 2 against stock.
9. **The tree runs three times with the rule, and once more for the full store.** A run with an
   empty store, a run with the check of the kept code, and the two runs of the measure. The run
   with `--refuse-jumps` is not made again: the rule of N6 and the write of the jumps do not
   change.
10. **The depot and the records.** The tree of holders runs with the new Julia in the depot of
    `projectured-julia-copy-parent`. The package files of that depot compile again for the new
    system image. Each new record goes into `holder-tree/record/equal-summary/` with a name that
    starts with `exact-`.
11. **The end of the earlier plan.** Step E7 measures with the bars of section 6 of the earlier
    plan, and step E8 writes the text that its step C9 names. Then both plans move to
    `plan/done/`. The earlier plan keeps the record of its stop at C8.

## 5. The steps

Each step ends with a commit. The plan gets the facts of each step.

### E1 The probe gets its cases — done (2026-12-14)

1. ~~Add the two cases of decision 8 to `GeneratorProbe` and to its driver.~~
2. ~~Run the probe with the stop of today and the Julia of `atomic-copies`: the record
   `exact-1-generator`.~~
3. ~~**The check:** each case gives the result of stock, with each stub.~~ It holds for the
   three cases with both stubs.
4. **The result:** in the case "only the callee changes", part a and part b put `made` and
   `call_constant` into the list. This is the cost that the plan takes away.

What the step made, and what it found:

- The driver takes a case: `macro`, `callee` and `generator-call`. Each case gives `step` a new
  body with an equal summary. The package has a new generated function, `made_weighted`, whose
  generator calls the function `weight`. The case `generator-call` changes `weight` from 1 to
  100.
- The driver compares the results of the mode `stop` with the results of the mode `stock`, and
  writes a line for each case and each stub.
- **The fact of section 2 holds.** In the case `generator-call`, stock gives
  `made_weighted(1) = 1` after the change. The change of `step` ended the code of
  `made_weighted`, so stock made new code, and the new run of the generator called the old
  `weight`.
- **The cost of the rule of today.** In each case, the cone has 3 members, and the list has
  each of them: `made` and `made_weighted` by part a, and `call_constant` by part b. In the
  cases `callee` and `generator-call` no body changes, so the exact rule can keep the three.

### E2 The change of Julia — done (2026-12-14)

1. ~~Make the branch and the worktree of decision 6.~~ Done: the worktree
   `/home/projectured/workspace/julia-generated-bodies` with no checkout, the built tree of
   `julia-atomic-copies` copied into it, and the five links of `usr/share/julia` set to the new
   tree.
2. ~~Write the entry type, its two kinds, the field of the trace, and the two places
   (decision 2).~~
3. ~~Write the five checks of decision 7.~~
4. ~~Build, and run the four tests of decision 7.~~ The build needed 5 min 24 s. The commit is
   `161b4589bd` on `generated-bodies` (local, not pushed). The build reports `54856e2c7e*`: it is
   from the work tree before the commit.
5. ~~**The check:** each test passes.~~ It holds:

   | The tests | `atomic-copies` | `generated-bodies` |
   | --- | --- | --- |
   | `worlds` | 235 pass | 235 pass |
   | `precompile` | 831 pass, 1 broken | 832 pass, 1 broken |
   | `atomics` | 12,333 pass, 1 broken | 12,333 pass, 1 broken |
   | `Compiler` | 554,518 pass, 50 broken | 559,161 pass, 50 broken |

   - `precompile` has the 1 new check. `Compiler` has 18 new checks: 14 in the new test set,
     and 4 in the test set of the trace of reused code. Its count moves between runs, because
     two of its files check random graphs.
   - The first run of `Compiler` gave 1 fail and 1 error, both in the new checks: the check
     with an entry of `nothing` used `precompile` with an abstract type, which `precompile`
     refuses for a method with a generator. The check now compiles a caller with an argument
     of type `Any`, and its generator reads the type of the argument.
6. **The result:** the system image has 185,932,704 bytes, 7,835,976 bytes (4.4 %) more than
   178,096,728.

What the step made, and what it found:

- **The code.** `Compiler/src/types.jl`: the type `GeneratedRead(instance, kind, value)`, the
  kinds `READ_BODY` and `READ_LIMIT_METHOD`, the union `ReadEntry`, and the third field
  `generated` of `ReadTrace`. `Compiler/src/utilities.jl`: `retrieve_code_info_and_read` gives
  the source and the entry of the body. Its value is `copy` of what `get_staged` gave, made
  before `retrieve_code_info` sets the field `parent`. `retrieve_code_info` stays, for place 3
  and for `OptimizationState`. `Compiler/src/inferencestate.jl`: the frame writes the entry into
  its stream after it is made. `Compiler/src/abstractinterpretation.jl`:
  `method_for_inference_heuristics` gets the frame of the caller as a fifth argument, and writes
  the entry of the limit method into its stream. `Compiler/src/stmtinfo.jl`: the three walks of
  `materialize_inference_edges` leave out each `ReadEntry`, `compute_read_trace` collects the
  entries also through each local proof, and `add_read_trace!` and `add_copy_reads!` keep them.
- **When no frame is made, no entry is written.** This is the case when the generator gives no
  body and the method has no source. The caller then has no frame of the callee: it holds no
  part of a body, and it takes the summary of an unknown call. So it needs no entry.
- **The system image holds 1,442 bodies in 262 traces, but only 408 pairs of a trace and an
  instance.** A trace holds the body of each frame of an instance, and a code instance with many
  frames with constant arguments of one generated method holds many equal bodies. The traces of
  the parser of `JuliaSyntax` hold up to 73 entries. The bodies have 345,267 statements in all.
  25 entries have the value `nothing`, and no entry is of a limit method. The trace keeps each
  entry: a step that keeps one entry of equal bodies needs the compare in the compiler, and it
  is not in this plan.
- **A field of a frame on the stack is also a read of a body.** The walk of the frames above a
  call compares the limit method of the callee with the field of the body of a frame on the
  stack (`method_for_inference_limit_heuristics(frame)`). That frame is of another method
  instance, and its own entry holds its body. A new inference of a member runs with another
  stack, so stock does not keep this read either. The read changes only how far inference
  widens a call, so kept code with another limit is still correct code.

### E3 The rule in the stop — done (2026-12-14)

1. ~~In `stop.jl`: the rule of decision 3, the compare of decision 4, the counts and the notes.
   Part b goes away.~~
2. ~~In `check_rules.jl`:~~
   - ~~Checks of the compare: two runs of one generator, a body with another statement, an array
     in a statement, an expression under `:copyast`, and `nothing` against a body.~~
   - ~~Checks of the rule on the small program: a member with the same body is kept, a member
     with another body goes into the list, and a member with a generator and no entry goes into
     the list.~~
3. ~~**The check:** each check of `check_rules.jl` passes with the Julia of `generated-bodies`.~~
   It holds: each of the 60 checks passes.

What the step made, and what it found:

- **The functions.** `GeneratorRuns` holds the results of the runs of one stop.
  `run_generator!` runs the generator of the method instance in the place of the instance of an
  entry (`find_new_instance`), once for each instance. It gives `missing` when no method with a
  generator has that place, and a `missing` result is "not the same". `find_generator_reason`
  walks the entries of a trace and gives the first reason. `has_own_body` finds the entry of a
  member itself. `is_same_body` and `is_same_statement` are the compare of decision 4.
  `get_limit_method` reads the field for the limit of a recursion as the compiler reads it.
- **The order in the scan of a code instance.** The check of the own body comes first, so the
  count `stop_generator` counts each member with a generator and no own entry that no earlier
  rule put into the list. The runs of the generators come last, and only for a member that is
  not in the list yet, so a member in the list for another reason runs no generator.
- **A program in one process keeps no code**, because no code is in an image. So the checks of
  the small program show the rule by the notes: the two members whose generator gives the same
  body get no note of a rule, and stay quiet code (`stop_in_no_image` = 3 in place of 1).
- **The program of the check has a new macro**, `@check_scale`, in two generated bodies. The
  change gives it the result 100 in place of 1. The stop runs 4 generators in 1,583 μs (the first
  runs compile the generators).

### E4 The probe with the rule — done (2026-12-14), after a stop by section 7

1. ~~Run the probe with the rule and the Julia of `generated-bodies`: the record
   `exact-4-generator`.~~
2. **The check — each item must hold:**
   - Each case gives the result of stock, with each stub. **It holds** for the three cases with
     both stubs.
   - In the case "the macro changes", `made` and `call_constant` are in the list by
     `stop_generator_body`. **It holds.**
   - In the case "only the callee changes", `made` and `call_constant` are kept. **It does not
     hold.** `made`, `call_constant` and `made_weighted` are in the list by
     `stop_generator_body`, in the cases `callee` and `generator-call`, with both stubs.

So section 7 stopped the work at this step. The owner said "yes, leave it out and continue the
plan": the compare leaves out the field `has_image_globalref` (decision 4), and
`check_rules.jl` has a check for it (61 checks pass). The second run of the probe
(`exact-4-generator/output.txt`) holds each item:

| The case | Stock after the change | The list of the stop | Kept |
| --- | --- | --- | --- |
| `macro` | `made(1) = 100`, `call_constant(2) = 102`, `made_weighted(1) = 1` | `made`, and `call_constant` by the body of `made_apart` | `made_weighted` |
| `callee` | `made(1) = 1`, `call_constant(2) = 3`, `made_weighted(1) = 1` | none of the three | `made`, `call_constant`, `made_weighted` |
| `generator-call` | `made(1) = 1`, `call_constant(2) = 3`, `made_weighted(1) = 1` | none of the three | `made`, `call_constant`, `made_weighted` |

The stop gives the result of stock in each case, with both stubs. It runs 3 generators in 1.8
to 2.0 ms. The list holds only `step`, the changed method, when no body changes.

The result of the first run (`exact-4-generator/output-with-the-field.txt`):

| The case | Stock after the change | The list of the stop |
| --- | --- | --- |
| `macro` | `made(1) = 100`, `call_constant(2) = 102`, `made_weighted(1) = 1` | `made`, `call_constant`, `made_weighted` by `stop_generator_body` |
| `callee` | `made(1) = 1`, `call_constant(2) = 3`, `made_weighted(1) = 1` | the same three, by `stop_generator_body` |
| `generator-call` | `made(1) = 1`, `call_constant(2) = 3`, `made_weighted(1) = 1` | the same three, by `stop_generator_body` |

The stop gives the result of stock in each case. Each trace holds the entry of its body: the
trace of `call_constant` holds the body of `made_apart`, from its frame with a constant argument.
The stop runs 3 generators in 1.5 to 1.9 ms.

What the step found:

- **One field differs, and only one.** A script compared the stored body of `made` and of
  `made_weighted` with a new run, field by field. Each field is the same except
  `has_image_globalref`: `false` in the stored body, `true` in the new run.
- **The field holds a fact of the process, not of the generator.** `jl_code_for_staged` calls
  `jl_resolve_definition_effects_in_ir`, and that function sets the field when a statement is a
  `GlobalRef` to a module that is in an image (`src/method.c:592-596`). The run that the trace
  holds was in the process that compiled the package file, where the module `GeneratorProbe` is
  not in an image yet. In the process that loads the file, the module is in an image. So each
  body of a generator of a package, in the package file of that package, differs from each
  later run in this field.
- **The field is derived from the statements, which the compare also compares.** Two bodies
  whose `GlobalRef` statements are `===` name the same modules, so they can differ in this field
  only by the state of those modules in the process.
- **No reader of a body that inference takes reads the field.** The only reader is
  `scan_new_method!` (`Compiler/src/bindinginvalidations.jl:178`), through
  `has_image_globalref(m::Method)` (`base/runtime_internals.jl:2115`). It reads the stored
  source of a method, to choose which methods a load scans for bindings. The compressed form of
  an inferred source also holds the flag (`src/ircode.c:1034`), and no code reads it there.
- **The generators of `Base` are not touched.** A second script compiled a package file with
  callers of `Base.structdiff` and `merge`. Their traces hold no generated entry: each caller
  takes the stored code of the callee, which the rule of the copy covers.

### E5 The tree with the rule — done (2026-12-14)

1. ~~One run with an empty store (`exact-5`). It is the first run with the new system image, so
   its setup compiles the package files again.~~ The run needed 2 min 03 s. R loaded the test
   package in 34.3 s, against 1.4 s in `current-5a`: the compile of the package files.
2. ~~**The check — each item must hold:**~~ Each item holds:
   - ~~Each test part ends with `done`.~~ 46 of 46 part runs.
   - ~~The stock check refuses no code, no part compiles an old body, and no load adds one.~~
   - ~~No member fails the test of the summaries.~~ `stop_failed` is 0 in each holder.
   - ~~The count `stop_generator` is 0 in each holder.~~
   - ~~No entry of a generator of `Base` gives another body.~~ No entry gives another body:
     `stop_generator_body` and `stop_generator_limit` are 0 in each holder.
   - ~~The counts of the compiler child and of the holder are the same in each holder.~~ The
     20 counts of the rules are the same in each holder.
3. **The result:**

   | The count, B1 / B2 / W1 / W2 | `current-5a` | `close-8a` | `exact-5` |
   | --- | --- | --- | --- |
   | `stop_cone` | 7,010 / 20,784 / 8,379 / 49,355 | 7,010 / 20,779 / 8,357 / 49,316 | 7,010 / 20,784 / 8,379 / 49,355 |
   | `stop_list` | 6 / 2,776 / 102 / 937 | 29 / 2,845 / 104 / 1,050 | 6 / 2,776 / 102 / 937 |
   | `stop_kept` | 7,010 / 18,525 / 8,343 / 48,900 | 6,987 / 18,451 / 8,319 / 48,748 | 7,010 / 18,525 / 8,343 / 48,900 |
   | `stop_copy` | 0 / 2,205 / 36 / 273 | 0 / 2,224 / 36 / 321 | 0 / 2,205 / 36 / 273 |
   | `stop_generator_copy` | | 23 / 50 / 2 / 64 | |
   | `stop_generator_runs` | | | 5 / 4 / 1 / 8 |
   | `stop_generator_us` | | | 15,256 / 989 / 27 / 1,267 |
   | `jumps` | 1 / 419 / 31 / 264 | 18 / 449 / 33 / 302 | 1 / 419 / 31 / 264 |
   | `file_code` | 1,106 / 4,366 / 1,135 / 1,928 | 1,129 / 4,434 / 1,137 / 2,058 | 1,106 / 4,366 / 1,135 / 1,928 |

   The cone, the list, the kept code, the jumps and the code of each file are the same as in
   `current-5a`, the run before the rules of the doors. The last result of W0 / W1 / W2 came
   2.3 / 8.4 / 19.3 s after the edit.

What the step found:

- **Few members of the cone hold a generated entry:** 5 / 4 / 1 / 8 runs. The members of part b
  held a copy of the stored code of a generator of `Base`, and the rule of the copy keeps them
  when that code stays valid.
- **The first runs of a stop compile the generators.** B1 runs 5 generators in 15.3 ms, the later
  stops run 1 to 8 in 0.03 to 1.3 ms.
- **6 calls of the records do not resolve with the new Julia:** 10 in place of 4. Each one is a
  call of a closure of the compiler, such as `Base.Compiler.var"#93#94"`, in the records of
  `test_roster_table`, `test_file_workload` and `test_window_wrap`. The change adds one closure
  to `collect_callee_reads!`, so each later closure of the compiler has another number, and the
  records name the old numbers. A script that resolves the records as the holder does shows it
  with each Julia: 4 with `atomic-copies`, 10 with `generated-bodies`. The holder does not mark
  these 6 calls, so a part compiles such a closure when it calls it.

### E6 The check of the kept code — done (2026-12-14)

1. ~~One run with `--check-stop` (`exact-6`).~~ The run needed 2 min 09 s. Each of the 46 part
   runs ends with `done`, and no part compiles an old body.
2. ~~**The check:** the kept method instances with a different source are among those of
   `current-4` (1 in B2, 12 in W2), and none has a different summary.~~ The check holds:

   | The count, B1 / B2 / W1 / W2 | `current-4` | `exact-6` |
   | --- | --- | --- |
   | `check_kept` | 7,010 / 18,496 / 8,343 / 48,754 | 7,010 / 18,496 / 8,343 / 48,754 |
   | `check_source_compared` | 3,502 / 7,969 / 3,738 / 13,880 | 3,502 / 7,969 / 3,738 / 13,880 |
   | `check_source_different` | 0 / 1 / 0 / 12 | 0 / 1 / 0 / 6 |
   | `check_summary_different` | 0 / 0 / 0 / 0 | 0 / 0 / 0 / 0 |

   The 1 instance of B2 is the same, `_make_sized_picture_file`. The 6 instances of W2 are among
   the 12 of `current-4`.

What the step found:

- **6 differences of `current-4` do not occur:** the 5 instances of `is_undo_step` with a
  `CompoundOperation`, and `_is_no_edit`. In `current-4`, the kept source calls
  `Base._all` and the new source calls `Base.var"#all#833"`. Step S5 of the plan of the stop
  showed that such differences come from the stock compiler: a local result against a result of
  the cache. I did not look for the cause that removes these 6 with the new Julia.

### E7 The measure — done (2026-12-14)

1. ~~One run with an empty store (`exact-7a`), and one run with the full store (`exact-7b`).~~
   In each run, each of the 46 part runs ends with `done`, and no part compiles an old body.
2. ~~**The check:** each bar of section 6 holds.~~ Each bar holds:

   | The measure | The stock way | `current-5a` | `exact-7a` | `current-5b` | `exact-7b` |
   | --- | --- | --- | --- | --- | --- |
   | The edit to the last result, W0 / W1 / W2 | 56.4 / 26.1 / 113.9 s | 2.2 / 8.2 / 18.3 s | 2.3 / 8.3 / 18.9 s | 2.2 / 8.1 / 18.5 s | 2.3 / 8.2 / 18.8 s |
   | The three worktrees are ready | 284.6 s | 58.5 s | 59.9 s | 13.5 s | 13.8 s |
   | The peak of the sum of Pss after the edit | 12,033 MB | 2,812 MB | 2,805 MB | 2,974 MB | 2,957 MB |
   | The processor time after the edit | 301 s | 40 s | 43 s | 41 s | 42 s |
   | The compiler child, W0 / W1 / W2 | | 2.0 / 2.1 / 11.3 s | 2.0 / 2.1 / 11.8 s | 1.9 / 2.1 / 11.4 s | 2.0 / 2.2 / 11.6 s |

   - **The first bar holds:** each measure of `exact-7a` and `exact-7b` is better than the stock
     way.
   - **The second bar holds:** the last result of W0 / W1 / W2 comes 5 / 1 / 3 % later than in
     `current-5a`, and 5 / 1 / 2 % later than in `current-5b`. The bar is 10 %.
   - **The cause of the stop of C8 is gone:** the compiler child of W1 needs 2.1 s and 2.2 s,
     against 4.7 s and 4.6 s in `close-8a` and `close-8b`. In `close-8a`, part b put
     `test_roster_table` and `var"#_make_application_editor#kw_body#17"` into the list of W1. In
     `exact-5`, the three counts of the rule of the generators are 0 in W1, and its list has
     102 members, as in `current-5a`. So the stop keeps the two.

### E8 The result goes into the study — done (2026-12-14)

1. ~~Write into `equal-summary/README.md`: the rules of D6, D7 and N6 as they are in the code, the
   probes, the counts, the measure, and the facts of section 2 of both plans that the study does
   not have. The fact of step C6 of the earlier plan goes there as an open point: after a way
   back, the rule of the reached parts can select one part less.~~ The new section "The rules of
   D6, D7 and N6". The rule of D4 is now a part of the rule of the generators, so the table of
   the rules of the audit says so.
2. ~~Update the lines of `holder-tree/README.md`, `one-server/README.md`,
   `design/tour-server.md` and `plan/pending/README.md` that say that the rules are proposed.
   `holder-tree/README.md` gets the option `--refuse-jumps`, the two branches of Julia, the new
   probes and the new records.~~ `holder-tree/README.md` also gets a column of `exact-7a` and
   `exact-7b` in the table of the stop.
3. ~~Move this plan and the earlier plan to `plan/done/`.~~

## 6. The measures and their bars

The numbers are those of the records (1 MB = 1,024 kB).

| The measure | The stock way | Before the rules (`current-5a`, `current-5b`) | Part a and part b (`close-8a`, `close-8b`) |
| --- | --- | --- | --- |
| The edit to the last result, W0 / W1 / W2, empty store | 56.4 / 26.1 / 113.9 s | 2.2 / 8.2 / 18.3 s | 2.3 / 10.9 / 19.2 s |
| The same, full store | | 2.2 / 8.1 / 18.5 s | 2.3 / 10.7 / 19.0 s |
| The three worktrees are ready, empty store and full store | 284.6 s | 58.5 and 13.5 s | 63.3 and 13.8 s |
| The peak of the sum of Pss after the edit | 12,033 MB | 2,812 and 2,974 MB | 3,133 and 3,145 MB |
| The processor time after the edit | 301 s | 40 and 41 s | 49 and 47 s |

The bars of E7, which are the bars of the earlier plan:

- Each measure of `exact-7a` and `exact-7b` is better than the stock way.
- The last result of each worktree comes at most 10 % later than in `current-5a` and
  `current-5b`.

What the rule can change:

- The three generators of `Base` give the same body after each change of the tree. So the list
  of each holder can go back to the list of `current-5a`, with the 1 member of part a of W2
  kept when its body is the same.
- The stop runs each generator of an entry once in the compiler child and once in the holder. A
  run of `Base.structdiff` needs 0.016 ms. A generator of a package that has no machine code
  compiles in the process that runs it.
- The trace of each code instance with a frame of a generated method holds a body. The package
  files and the system image grow. Step E2 gives the size of the system image.

## 7. What can stop the work

When one of these is true, the work stops at that step, and the report says what was found. The
plan gets no new step for a way around it.

- In E1, a case gives a result that is not the result of stock. Then a fact of section 2 is
  wrong.
- In E2, a test of Julia fails, and the cause is the change.
- In E4, a case gives a result that is not the result of stock, or a member of the case "only
  the callee changes" is not kept.
- In E5, a check fails.
- In E6, a kept method instance that is not in `current-4` has a different source or summary.
- In E7, a bar of section 6 does not hold.

## 8. Not in this plan

- The rule of the reached parts after a way back. Step C6 of the earlier plan found that a later
  change can then select one part less. Step E8 writes it into the study as an open point.
- A generator whose two runs in one world give different bodies. The member then goes into the
  list at each change, which is correct and costs time. Stock has the same input for such a
  generator.
- A proof that the kept code is correct. These stay open: an image for more than one processor
  target, the passes that a plugin of LLVM registers, the two inputs that the stop does not
  compare (`JULIA_LLVM_ARGS` and `gcstack_arg = 0`), and the check of the kept code, which is
  not exact with the stock compiler.
- The exit of a compiler child, and the sum of Pss at rest.
- A push of a branch, a change of the tree `julia-compiler-server-1.14`, and the code of the
  product in `src/` of this repository.
