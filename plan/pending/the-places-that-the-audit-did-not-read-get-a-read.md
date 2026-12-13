# The places that the audit did not read get a read

> **Status (2026-12-13): in work.** The owner said "now do the read of the places the audit did not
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
  functions have the generator `Base.SyntaxGeneratedFunctionStub` (`base/syntax.jl:910-921`).
  `has_own_generator` in `stop.jl:423-428` takes that generator as a standard one.
- The runtime runs each generator in the world of the definition of its method
  (`jl_code_for_staged`, `method.c:800-803`). The standard stub lowers the generated body with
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

### R1 The generator path of JuliaLowering

Read the stub of `JuliaLowering` and the path of a generated function in the runtime and in
inference. Probe the macro of a generated body, if the read shows a door.

### R2 The wrappers of the code generator

Read `emit_specsig_to_specsig`, `gen_invoke_wrapper` and the wrapper of `@cfunction` after line
8548 of `codegen.cpp`.

### R3 The check at the load, and the interpreter

Read the check of the code instances at the load of an image (`staticdata_utils.c`,
`staticdata.c`, `Compiler/src/reinfer.jl`) and the interpreter (`interpreter.c`), from the
survey.

### R4 The parts of an image

Read the parts of an image apart from the link of a call (`aotcompile.cpp`, the tables that a
load fills in `staticdata.c`), from the survey.

### R5 EscapeAnalysis and the tfuncs

Read what the escape analysis of a caller takes from a callee, and each tfunc that reads more
than the types of its arguments, from the survey.

### R6 The function passes of LLVM and the back end

Read each function pass and loop pass of `src/pipeline.cpp`, the analyses that they use, and the
lowering of a call in the back end of x86, from the survey: what each reads of a called function.

### R7 The result

Write the result into the study: a section with a table for each place, the doors with their
evidence and their proposed rules, and the lists "What the audit did not read" and "What is
open". Update the READMEs, delete the copy of LLVM, and move this plan to `plan/done/`.

## 5. When the plan stops

- If a door needs a change of Julia, the plan records it and changes no Julia.
- If a place needs more than a read and one small probe, the plan records it as "not sure".
