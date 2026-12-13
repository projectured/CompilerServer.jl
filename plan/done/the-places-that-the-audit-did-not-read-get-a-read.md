# The places that the audit did not read get a read

> **Status (2026-12-13): done.** The read found two doors with a probe each, D6 (a macro in a
> generated body) and D7 (a copy of `ExpandAtomicModifyPass` in an image), and one case that is
> not sure, N6 (a jump that fails, and new code of the file). Each has a proposed rule in the
> study, and no rule is in the stop. The owner said "now do the read of the places the audit did not
> read", after a "yes" to the recommendation of a read of these places before the work on the exit
> of the compiler child. The decisions of section 3 are proposals of the assistant.

## 1. What this plan does, and why

- **The goal** is the goal of the session: a more efficient use of the resources and a shorter
  development cycle, with a tree of holders that beats the stock way in each measure. The owner
  said "correctness is important". The stop of a change at an equal summary gives the gain, so
  the kept code must be correct.
- **The problem.** The audit of each place that reads a callee
  (`documentation/study/one-server/equal-summary/README.md`, "The audit") did not read six places
  (its section "What the audit did not read"). At each of them, a kept caller can take more of a
  callee than the stop compares, or kept code can reach old code:
  1. the function passes of LLVM, and the back end apart from the options that work across
     functions;
  2. `emit_specsig_to_specsig` and `gen_invoke_wrapper` in `codegen.cpp`, and the wrapper of
     `@cfunction` after line 8548;
  3. the generator path of `JuliaLowering`;
  4. the check of the code instances at the load of an image, and the interpreter;
  5. the parts of an image, apart from the link of a call;
  6. `EscapeAnalysis.jl`, and the tfuncs apart from `return_type`.
- **What the plan does.** It reads each place with the three statements and the classes of the
  audit, and it writes the result into the study.
- **This plan gives no proof.** It closes the list of the places that the audit named. A door
  that the read finds gets a proposed rule, and the owner decides.

## 2. The facts

- The tree of the read is `julia-current-code` at `579d3af441`, the Julia of the stop. The
  audit read `julia-read-trace` at `7affc5401f`, its parent.
- The LLVM of that Julia is 23.1.4, the branch `julia-23.1.4-1` of `JuliaLang/llvm-project`
  (`deps/llvm.version`).
- `JuliaLowering` is the lowering of this Julia: `Base.jl:334` and `init_frontend`
  (`client.jl:711-718`) activate it, unless `JULIA_USE_FLISP_LOWERING` is set. Its generated
  functions have the generator `Base.SyntaxGeneratedFunctionStub` (`base/syntax.jl:910-920`).
  `has_own_generator` in `stop.jl:423-428` takes that generator as a standard one.
- The runtime runs each generator in the world of the definition of its method
  (`jl_code_for_staged`, `method.c:805`, 811). The standard stub lowers the generated body with
  `jl_lower` in the latest world (`base/expr.jl:1846-1847`). The stub of `JuliaLowering` expands
  the macros of the generated body in the world of the inference
  (`JuliaLowering/src/runtime.jl:274`). Both store only the bindings of the body as edges.
- No generator of this Julia is a `Core.CachedGenerator` (`boot.jl:1015`). So inference runs the
  generator again for each inference of a method instance (`get_staged`,
  `Compiler/src/utilities.jl:83-92`).

## 3. The decisions

These decisions are proposed by the assistant.

1. **The method.** Each place gets the classes of the audit: summary, trace, choice, run time,
   door, not sure. A place that reads a callee in the same way with the stop and without it is
   "as stock".
2. **The source of LLVM.** A sparse copy of the public repository at the branch
   `julia-23.1.4-1` goes into `/var/tmp/llvm-julia-23.1.4-1`, and the plan deletes it at the
   end. The request names only the public repository.
3. **The surveys.** Three surveys by agents give the places of 1, of 4 and 5, and of 6. The
   assistant reads 2, 3 and the interpreter. Each door, and each place that a result rests on,
   is read again by the assistant, as in the audit.
4. **A probe for a door.** When one process can show a door, a small probe in
   `equal-summary/trace/` shows it, in a job of `bounded-run`, with the Julia of
   `current-code`. Else the door is "read".
5. **No rule in this plan.** A door gets a proposed rule in the study. No code of the stop
   changes.

## 4. The steps

### R1 The generator path of JuliaLowering — done (2026-12-13)

1. ~~Read the stub of `JuliaLowering` and the path of a generated function in the runtime and in
   inference.~~ Done. The stub runs the generator in the world of the definition (the runtime sets
   it), as the standard stub. Then it lowers the generated body in the world of the inference:
   macro expansion (`MacroExpansionContext(ex0, world, true)`, `runtime.jl:274`) and the
   desugaring (`expand_forms_2(ex1, world)`, line 281). It stores the bindings of the body as
   edges (lines 291-300), as the standard stub (`base/expr.jl:1859-1868`). So `has_own_generator`
   is right to take it as a standard one for D4.
2. ~~Probe the macro of a generated body.~~ Done: `trace/generator_macro_probe.jl`, output in
   `holder-tree/record/equal-summary/unread-generator`. **A door (D6).** The generated body uses a
   macro, and the change gives the macro and a callee with an equal summary a new body. Stock
   ends the generated code through the callee, infers it again, runs the generator again, and
   expands the new macro: `made(1)` is 100. The keep gives the old expansion: 1. A change of the
   macro alone gives 1 also in stock, because no edge names the macro. The standard stub (with
   `JULIA_USE_FLISP_LOWERING=1`) gives the same four results.

### R2 The wrappers of the code generator — done (2026-12-13)

1. ~~Read `emit_specsig_to_specsig`, `gen_invoke_wrapper` and the wrapper of `@cfunction` after
   line 8548 of `codegen.cpp`.~~ Done. The two converters (`codegen.cpp:7895-8050`, 8858-8935)
   read only their parameters: the types of the two entries, the result type, the constant
   result (`emit_abi_constreturn`, line 8191) and the target entry. `emit_abi_converter` and
   `emit_abi_dispatcher` (lines 8132-8180) give them `get_ci_abi`, `rettype`, `specTypes` and the
   entry, or a call through `emit_tojlinvoke`. Class: summary, and the entry. The wrapper of
   `@cfunction` calls Julia through `emit_abi_call` (line 8548; the function is at line 8231): at
   each call it compares the world counter with the world of its cached target, and calls
   `jl_get_abi_converter` when they differ (line 8267). Class: run time, the lookup.

### R3 The check at the load, and the interpreter — done (2026-12-13)

1. ~~Read the check of the code instances at the load of an image (`staticdata_utils.c`,
   `staticdata.c`, `Compiler/src/reinfer.jl`) and the interpreter (`interpreter.c`), from the
   survey.~~ Done, no door.
   - The check never changes a code instance that was in memory before the load: one whose last
     world is not the sentinel gives its own range at once (`reinfer.jl:236-242`). An edge that
     names a replaced method is not valid (`method_is_latest_which`, lines 785-792). A callee code
     instance gives its range to the caller (lines 377-409), so the check trusts each code
     instance that the stop made valid again: the claim of the stop. The activation gives a code
     instance of the file only its first world (`staticdata_utils.c:957`).
   - The interpreter runs the lowered source of a method (`jl_code_or_ci_for_interpreter`,
     `interpreter.c:880-919`), and each call in it goes through dispatch in the current world. A
     statement `:invoke` comes to the interpreter only in an opaque closure from optimized IR,
     which runs in its own world (`jl_interpret_opaque_closure`, line 988): as stock, and the section "A difference from stock
     in an old world". A callee whose entry is the interpreter is reached through `jl_invoke`
     (the trampoline of the link), so the rule of `current-code` covers it.

### R4 The parts of an image — done (2026-12-13)

1. ~~Read the parts of an image apart from the link of a call (`aotcompile.cpp`, the tables that a
   load fills in `staticdata.c`), from the survey.~~ Done, no new door.
   - The partitions put a caller and each callee of a direct call into one partition
     (`partitionModule`, `aotcompile.cpp:1843-1935`), and the pipeline has no inliner apart from
     `AlwaysInlinerPass`. The inline step writes a copy entry for the function of an atomic
     modify each time it makes `:invoke_modify` (`inlining.jl:1596`). R6 shows that the pass of
     the atomic modify copies more than that function.
   - The slot of a thunk gets `specptr.fptr` of a code instance of another image, one time at the
     load (`staticdata.c:2925-2931`). The link can take an equal code instance of the same method
     instance in place of the one that the edge names (`jl_get_ci_equiv_range`,
     `aotcompile.cpp:1175-1177`). Both reach an old entry of a method instance, and the stop
     writes a jump at `specptr` of each old code instance of a member (`stop.jl:952-981`). One case
     is not sure: when a jump fails (D5), the rule ends the kept callers again, but new code of the
     file that the link bound to that entry is not yet a caller, because the check inserts its
     back edges after the stop. The count of failed jumps is 0 in each run.
   - The data of a `@cfunction` in a file start with the world 0, so the first call asks
     `jl_get_abi_converter`. It takes the cached code instance only while that one is valid
     (`runtime_ccall.c:430-435`): run time, the lookup.
   - Clones for more than one target: this build has one image target
     (`Base.current_image_targets()`), so no image of the tree has clones. An image for more than
     one target stays not examined.
   - Code parts of a store link by name (`aotcompile.cpp:1141-1170`). The tree sets no provider
     (`src/changes.jl`, `holder_tree.jl`), so the file of a compiler child has no code part.

### R5 EscapeAnalysis and the tfuncs — done (2026-12-13)

1. ~~Read what the escape analysis of a caller takes from a callee, and each tfunc that reads more
   than the types of its arguments, from the survey.~~ Done, no door. The escape analysis of a
   caller reads one thing of a callee at a statement `:invoke`: its escape facts in
   `analysis_results`, or, with none, a flag from its effects (`escape_invoke!`,
   `ssair/EscapeAnalysis.jl:964-974`; `GetNativeEscapeCache`, `optimize.jl:721-738`). The stop
   compares both (`stop.jl:680-685`, and the effects). Two places use the result for the code of
   the caller: the refined effects (`optimize.jl:747-748`) and the choice of a finalizer inline
   (`ssair/passes.jl:1847`). A caller that holds a copy of a callee A reads the facts of a
   callee B of A through that copy; when B fails the test, the walk ends A and then the caller.
   The tfuncs: about 135 of 151 read only the types of their arguments. The others read a method
   table or a binding (stock edges), the summary of a callee, or take a body through the inline
   step with a trace entry (`abstract_modifyop!`, `abstract_finalizer`). The run of
   `recursion_relation` (`abstractinterpretation.jl:847`) is in the audit already: choice, no
   edge, as stock. The choice of `try_inline_finalizer!` not to inline reads the source of the
   finalizer and writes no entry (`ssair/passes.jl:1647-1651`): class choice, the caller keeps a
   plain call.

### R6 The function passes of LLVM and the back end — done (2026-12-13)

1. ~~Read each function pass and loop pass of `src/pipeline.cpp`, the analyses that they use, and
   the lowering of a call in the back end of x86, from the survey: what each reads of a called
   function.~~ Done. **A door (D7).**
   - The pipeline has no inliner apart from `AlwaysInlinerPass`, no `IPSCCP`, no inference of
     function attributes, no `GlobalsAA` and no `TailCallElim` (`pipeline.cpp:339-395`, 588,
     657). The walk of the call graph runs only when a plugin registers a pass, and Julia
     registers none (lines 383-391). The alias analyses are `BasicAA`, `ScopedNoAliasAA` and
     `TypeBasedAA` (lines 752-758). The target x86 adds none.
   - The other passes and the back end read of a callee only its type, its calling convention,
     its attributes, its linkage and its name. Julia sets the attributes of the function of a
     code instance from the types of the arguments and the result type (`get_specsig_function`,
     `codegen.cpp:8934-9160`), with no `nounwind`, `willreturn` or `memory`. The calling
     convention is a part of the form of the entry. A match with a library function
     (`TargetLibraryInfo::getLibFunc`) needs the exact name, and the name of a code instance has a
     prefix such as `julia_` and a number, so it never matches. Class: summary.
   - Two reads of a callee choose only how the caller is compiled: the inline candidates of the
     loop unroll (`CodeMetrics.cpp:141-152`, a function with internal linkage and one use) and
     the rule of `InstCombine` for two calling conventions that differ
     (`InstCombineCalls.cpp:4947-4955`, only for a callee with a body in the module; Julia gives
     the call and the function the same convention). Class: choice.
   - `MultiVersioningPass` reads the bodies of the functions of an image to choose clones
     (`llvm-multiversioning.cpp:98-118`, 277-360). It runs only for an image, and this build has
     one image target, as R4 says.
   - **`ExpandAtomicModifyPass` copies a body and writes no trace entry.** For each atomic modify,
     it inlines the helper and then the function of the modify. Then, for at most two more
     levels, it reads and inlines the function that the last one calls with the old value, if
     that body is in the module (`llvm-expand-atomic-modify.cpp:359-396`). An image gives no
     safepoint at the entry to a code instance with an inlining cost below `UINT16_MAX`, so that
     the pass can inline it (`aotcompile.cpp:1259-1260`). A partition keeps a caller and its
     callees together. The JIT gives each code instance a safepoint at its entry
     (`jitlayers.h:445`, `codegen.cpp:9726`), and its fence and its call stop the match
     (`canReorderWithRMW`, lines 180-206).
   - The probe `trace/atomic_copy_probe/` shows the copy, output in
     `holder-tree/record/equal-summary/unread-atomic-copy`. `change_through!` gives
     `apply_noinline` to `@atomic`, and `apply_noinline` calls `add_value` with a call-site
     `@noinline`. In the package file, the machine code of `change_through!` is `lock xadd` with
     no call: the add of `add_value`. The trace of `change_through!` names `apply_noinline` as a
     copy. The trace of `apply_noinline` is empty, and its inferred code holds
     `invoke add_value`. So after a change of `add_value` with an equal summary, the stop keeps
     the old add in `change_through!`, and the jump at the old entry of `add_value` is not on its
     path. Stock ends `change_through!` through the back edges.
   - The Julia of the probe reports `7affc5401f*`: it was built at 20:42 from the work tree that
     became `579d3af441` at 21:00.
   - The sparse copy of LLVM did not hold `AggressiveInstCombine` and `IPO`, so the read added
     them. `AggressiveInstCombine` reads a callee only through `getLibFunc`
     (`AggressiveInstCombine.cpp:2095-2101`). `GlobalOpt` is a module pass, in N4 of the audit.

### R7 The result — done (2026-12-13)

1. ~~Write the result into the study: a section with a table for each place, the doors with their
   evidence and their proposed rules, and the lists "What the audit did not read" and "What is
   open". Update the READMEs, delete the copy of LLVM, and move this plan to `plan/done/`.~~
   Done. The section "The read of the places that the audit did not read" of
   `equal-summary/README.md` takes the place of the list "What the audit did not read". It has
   one table of 19 places, D6, D7 and N6 with their evidence, and four proposed rules: D6, two
   forms of D7, and N6. The assistant recommends the rule of D6 and the form of D7 in the
   compiler. A third form of D7, a safepoint at each entry in an image, is not proposed, because
   it makes stock code slower. The row of `ExpandAtomicModifyPass` in the table of the audit, "The
   answer", "The places that are not sure", "Not examined", "What is open" and "The sources"
   changed with it, and so did `holder-tree/README.md`, `one-server/README.md`,
   `design/tour-server.md` and `plan/pending/README.md`. The copy of LLVM and the depot of the
   probe in `/var/tmp` are deleted.

## 5. When the plan stops

- If a door needs a change of Julia, the plan records it and changes no Julia.
- If a place needs more than a read and one small probe, the plan records it as "not sure".
