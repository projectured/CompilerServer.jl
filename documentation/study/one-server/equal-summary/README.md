# The stop of a change at an equal summary

A method gets a new body. Its result type and its effects stay the same. Which
code must Julia make again? This study reads the source of Julia to answer that
question. It changes no code and it runs nothing.

The tree is `julia-fork-threads`: Julia 1.14 with the changes of the compiler
server. Each line number in this document is a line of that tree.

Three words are used in one sense each:

- The **summary** of a code instance is what a caller can read without the
  body: the result type, the type of the exception, the constant result, the
  effects, and the escape facts of the arguments.
- The **cone** of a change is each caller that the walk of Julia reaches from a
  changed method.
- A code instance **ends** when Julia writes its last valid world.

## The answer

- **Julia has no stop.** The replace of a method ends each caller, and each
  caller of a caller. No step compares a result type or an effect.
- **A stop is possible with the data model that Julia has.** The walk writes
  only the last valid world of a code instance and the lists of callers. It
  does not touch the entry points or the machine code. So an ended code
  instance can become valid again. The load of an image does that today.
- **The stop needs four parts:**
  1. a test that the new summary is equal to the old summary;
  2. a record of the callers that hold a copy of a body;
  3. a step that keeps the other callers valid;
  4. a jump from the old machine code to the new machine code.
- **Part 2 has a gap in Julia.** A caller records which code instance it used.
  It does not record how it used it. Debug information shows an inlined copy.
  Nothing shows a value that the compiler computed from the body.
- **Part 4 is the only part that writes machine code.** The machine code of a
  caller holds the address of its callee. No step of Julia changes that
  address after the link. The thunk for a call between two images has the form
  that the jump needs.
- **The gain is not measured.** The count gives its upper limit. For the large
  change of the platform sample, at least 87 of 13,514 ended method instances
  need new code. How many more is not known.

## The measure so far

The count comes from the platform sample
([holder-tree](../holder-tree/README.md), "The improvements of the platform
sample"). A compiler child counts the method instances that its change ends.

| Change | Ended method instances | Of a changed method | With an inlined copy of a changed method | Code instances that the child writes today |
| --- | ---: | ---: | ---: | ---: |
| B1 | 2,949 | 3 | 0 | 8,234 |
| B2 | 6,784 | 316 | 69 | 22,785 |
| W1 | 3,502 | 28 | 4 | 9,626 |
| W2 | 13,514 | 85 | 2 | 49,755 |

The third and the fourth column together are a lower limit of the code that a
stop keeps new. The fourth column reads the debug information, so it finds only
inlined copies. A caller that holds a value computed from a body is not in it.

An earlier measure gives the other side. The measure P5 compared the typed
code of the callers of one commit of the kernel. Of 41,164 callers, more than
99.9 % came out equal ([the study](../README.md), "The stop of a change at an
equal summary").

The time that a stop can remove is the time of a compiler child. With the
improvements, the child of W2 needs 28.4 s: 10.3 s of inference, 9.5 s in LLVM
on many threads, 1.4 s for the apply and the scans, and about 7 s for the rest.
How much of that stays for 87 method instances is not measured.

## What Julia does when a method gets a new body

1. `jl_method_def` makes a new `Method` object. `jl_method_table_insert`
   (`gf.c:4197`) adds it to the table and makes it active.
2. The activation finds the old method with the equal signature
   (`gf.c:4056`, `4083`). It calls `jl_method_table_invalidate` for the old
   method (`gf.c:4088`). The old method loses its mark as the latest method
   (`gf.c:4093`).
3. `jl_method_table_invalidate` (`gf.c:3275`) starts the walk at each method
   instance of the old method (`gf.c:3286-3291`).
4. `_invalidate_backedges` (`gf.c:2556`) reads the list of the callers of a
   method instance and clears it. For each caller it calls
   `invalidate_code_instance` (`gf.c:2508`).
5. `invalidate_code_instance` writes `max_world` of the caller
   (`gf.c:2527`). Then it walks the callers of that caller (`gf.c:2529`). It
   stops only at a code instance that already ended (`gf.c:2525`).
6. The activation drops the entries of the dispatch caches
   (`gf.c:4172-4180`). The world counter moves after all of that
   (`gf.c:4207`).

The facts that matter for a stop:

- The walk has no compare. A caller ends because it is in a list of callers.
- The walk writes `max_world` and the lists of callers. It does not write
  `invoke`, `specptr`, `inferred` or machine code.
- The code instances of the old method stay valid. The old method stays an
  object with its method instances. Dispatch does not find it.
- The new method is a new object. It has no method instance and no code.
- A holder runs the same walk. The load of a file of changes makes its methods
  active with the same function (`jl_activate_methods`,
  `staticdata_utils.c:935`, calls `jl_method_table_activate_with_record`,
  `gf.c:3980`).

Julia can make an ended code instance valid again, but only at the load of an
image. `insert_backedges` (`Compiler/src/reinfer.jl:119`) checks each code
instance of the image with `verify_method` (`reinfer.jl:221`). The check
compares the identity of methods and the ranges of worlds
(`method_is_latest_which`, `reinfer.jl:591`; `verify_invokesig`,
`reinfer.jl:938`). It infers nothing and it compares no summary. A code
instance that passes gets `max_world = ~0` from `jl_promote_cis_to_current`
(`gf.c:2254-2283`), together with each code instance in its `edges`.

## What a caller takes from a callee

The design map ([information-flow.md](../../../design/information-flow.md))
names three things that a caller reads of a callee. The source confirms them.

| The caller reads | When | What the caller keeps |
| --- | --- | --- |
| Which methods match | For each call that inference resolves | The methods, in its `edges` |
| The summary | For each call with an inferred target | Types and effect flags in its own code, the constant result, the form of the call in machine code |
| The body | When it inlines the callee, or computes with the body at compile time | A copy of statements, or a value that came from them |

### The summary

The summary is five fields of the code instance of the callee
(`julia.h:572-589`):

- `rettype`, the result type;
- `exctype`, the type of the exception;
- `rettype_const` with its flags, the constant or the partial result
  (`cached_return_type`, `Compiler/src/typeinfer.jl:1539`);
- `ipo_purity_bits`, the effects;
- `analysis_results`, the escape facts of the arguments
  (`GetNativeEscapeCache`, `Compiler/src/optimize.jl:718`).

The machine code of a caller reads two of them. The form of a call comes from
the signature, the static parameters and `rettype` (`uses_specsig`,
`codegen.cpp:3346-3401`). No input of that function comes from the body. A
callee with a constant result gets no call at all: the caller holds the value
(`codegen.cpp:6244-6245`).

So when the five fields are equal, the inference of a caller gives the same
result, and the form of the call stays the same.

### The body

A caller reads the body of a callee in five places:

- **Inline.** `resolve_todo` (`Compiler/src/ssair/inlining.jl:833`) takes the
  optimized source of the callee (`inlining.jl:871`) and copies it.
- **Constant propagation.** `const_prop_call`
  (`Compiler/src/abstractinterpretation.jl:1487`) infers the body again with
  the constant arguments. Its result is more exact than the summary.
- **Concrete evaluation.** `concrete_eval_call`
  (`abstractinterpretation.jl:1124`) calls the callee at compile time
  (`abstractinterpretation.jl:1146`) and keeps the value.
- **Semi-concrete evaluation.** `semi_concrete_eval_call`
  (`abstractinterpretation.jl:1403`) interprets the optimized code of the
  callee.
- **A copy at code generation.** `emit_always_inline` (`codegen.cpp:11078`)
  puts the code of a callee in the module of the caller, for a modify
  operation.

LLVM makes no other copy. The pipeline of Julia has no general inline pass. It
has only `AlwaysInlinerPass` (`pipeline.cpp:657`) and `GlobalOptPass`
(`pipeline.cpp:361`, `417`).

A copy can pass more than one level: A inlines B, and B inlined C. Then the
code of A holds statements of C.

A caller with a copy can get a new summary. After the optimizer, Julia computes
effects again from the optimized code (`refine_effects!`,
`Compiler/src/optimize.jl:743`), and that code holds the copies.

### The trace of a read

In each of the five places, the caller adds the code instance of the callee to
its `edges` (`add_inlining_edge!`, `Compiler/src/stmtinfo.jl:629-662`). But a
call that stays a call adds the same entry (`compileable_specialization`,
`inlining.jl:793`). So `edges` says: this caller named this code instance. It
does not say: this caller copied the body.

An inlined copy leaves one more trace. The debug information of the callee
joins the debug information of the caller. The count of this study uses that
trace. The other four places leave no trace of their own.

## How the machine code of a caller reaches a callee

| Form of the call | Where | How the callee is bound | Does it reach a new method? |
| --- | --- | --- | --- |
| Dynamic call (`jl_apply_generic`) | Each kind of code | The method table, at each call | Yes |
| Call through `jl_invoke` | A callee with static parameters to pass (`codegen.cpp:6250-6254`); a callee with no code at the link (`jitlayers.cpp:2705-2718`, `aotcompile.cpp:1188`) | The cache of the method instance, at each call | No. The method instance is of the old method. With no code there, Julia compiles the old body. |
| Direct call in one image | `aotcompile.cpp:1207` | An address, fixed at the link of the image | No |
| Direct call between two images | `aotcompile.cpp:983-1046`, `1182-1185` | A thunk `jmpq *slot`. The load writes the slot from `specptr` (`staticdata.c:2927-2931`). | No. But the slot is a data word. |
| Direct call in code of the JIT | `jitlayers.cpp:2688-2700` | The symbol of the code instance, at the link of the JIT | No |
| Constant result | `codegen.cpp:6244-6245` | The value is in the caller | It is a part of the summary |

In each direct form the callee is one code instance, and the address is fixed.
So a caller that stays valid calls the old machine code. This is the reason for
part 4.

## What the stop needs

### Part 1: the test

The test compares the five fields of the summary. It pairs an old method
instance with the new method instance of the equal types.

The test can run only after the whole change is applied. The inference of one
new body reads the summaries of the other new bodies.

The test runs for each code instance that gets new code, not only for the
changed methods. A caller with a copy can get new effects.

Its cost is the inference of the code that gets new code. For W2 that is the
lower limit of 87 method instances.

### Part 2: the callers that hold a copy

The rule is: a code instance needs new code when one of these is true.

- It is of a changed method.
- It holds a copy of the body of a code instance that needs new code.
- It reads the summary of a code instance whose summary changed.

All other code instances keep their code. The rule needs to know which callers
hold a copy. There are three ways.

| Way | What it does | Cost and block |
| --- | --- | --- |
| 2a. A record | The compiler writes a mark in `edges` before an entry that it read the body of. The five places write it. | A change in `Compiler/src`, and each reader of `edges` must step over the mark. The mark `PossiblyAmbiguous` is a model: its readers are in three files of `Compiler/src`. Each image must be made again to hold the marks. |
| 2b. No record | Each caller that names a code instance with new code is optimized again. Its new source is compared with its old source. The callers of an equal source stay. | No change of the stored form. More inference at each change. The compare must take a new code instance as equal to the old one that it replaces. The old source is kept only for a callee that can be inlined. |
| 2c. Debug information only | The rule takes an inlined copy from the debug information. | Not correct. It does not find the other four places. |

### Part 3: the other callers stay valid

| Way | What it does | Cost and block |
| --- | --- | --- |
| 3a. End, then make valid again | The stock walk runs at each definition. After the whole change, a new step writes `max_world = ~0` for each code instance that the rule keeps, and puts it in the list of callers of the new method instance. | The code is correct at each moment. It needs the list of what the walk ended. The walk can write that list (`jl_debug_method_invalidation`, `gf.c:2490`). `jl_promote_cis_to_current` is the model, but it does nothing when the world moved (`gf.c:2258-2262`). |
| 3b. No walk, end a given list | The activation does not walk for a replaced method. It ends the code instances of a list. | It needs the list before the activation. A holder has it, from the file. A compiler child does not: it knows the list only after the inference. |

A compiler child can use 3a, and a holder can use 3b.

### Part 4: the calls reach the new code

| Way | What it does | Cost and block |
| --- | --- | --- |
| 4a. A jump at the old entry | The first bytes of the old machine code become a jump to the new machine code. The fields `invoke` and `specptr` of the old code instance get the new entry points. | One mechanism for each direct form and for `jl_invoke`. No cost before a change, one more jump after it. It writes to a page of code. A jump to a full address has 14 bytes on x86-64. In an image, the write makes a private copy of a page of 4 kB. |
| 4b. A slot for each call | Each direct call goes through a data word, as a call between two images does today. A redirect writes the data word. | One more jump in each call of all code, at all times. Each image must be compiled again in this form. A note in the source names this form for the JIT (`jitlayers.cpp:2707`). |
| 4c. The method keeps its identity | The `Method` object stays and gets a new source. Its method instances get new code instances. | The calls through `jl_invoke` then reach the new code. The direct calls still need 4a or 4b. It changes what a method is in Julia. |
| 4d. Link the kept callers again | The object code of each kept caller is linked again with the new address. | Each holder gets its own copy of the machine code of the cone. That removes the shared memory. Not usable. |

The jump of 4a is correct because the form of a call comes from the signature
and the result type. An equal summary gives an equal form.

### The same parts in a holder

A holder loads the file that a compiler child wrote. With a stop, the file holds
only the code that the rule made new. The file must also carry two lists:

- the pairs of an old code instance and its new code instance;
- the code instances that end.

The holder makes the methods active with no walk (3b), ends the second list,
and writes the jumps and the entry points for the first list (4a). The record
parameter of `jl_method_table_activate_with_record` is the place for that
input.

Today the walk in a holder writes to each code instance of the cone. With a
stop, the holder writes only to the two lists. So a holder gets less memory of
its own. This is not measured.

### World numbers

A jump at the old entry gives the new body to each world. A task that started
in an old world gets the new code. Stock Julia gives it the old code.

This fits the statement "one version of a function in a process". No code of
the project runs in a holder at the load. A part is a fork that starts after
the load.

## What stays as today

The stop is for one kind of change: a new body with an equal signature. The
other kinds change which methods match, so the stock walk stays for them:

- a method with a new signature, and a method that an edit deletes;
- a change of a binding or of a type. For a binding, Julia selects the first
  code instances by the exact entry in `edges` or in the source
  (`Compiler/src/bindinginvalidations.jl`). The walk then goes on from them.

A change with a different summary is not a special case. The callers that read
the summary get new code, and the test runs again for each of them.

## Not examined

- A thread that runs the old body at the moment of the jump. In a holder and at
  the end of an apply, no thread runs code of the project.
- A function whose machine code is shorter than the jump. The alignment of
  functions was not read.
- The write to a page of code of an image on a system that forbids it.
- An image for more than one processor target. It has clones of each function
  (`llvm-multiversioning.cpp`).
- A group of functions that call each other, and its summary.
- An opaque closure, a generated function, and a call with `invoke`.
- The memory that the old code instances keep.
- The equality of two values of `analysis_results`.

## The probes that this study proposes next

Each probe is smaller than the next one.

1. A count with no change of Julia. For each change of the platform sample:
   the ended code instances that name a code instance of a changed method in
   their `edges`. This is the number of callers that way 2b optimizes again at
   the first level.
2. The record of way 2a on a branch of Julia. Only `Compiler/src` changes. The
   platform sample then counts the copies that the debug information does not
   show. A compare of typed code, as in P5, checks the record.
3. The jump of way 4a alone. One function of an image gets a new body. A kept
   caller calls it. The probe measures the result and the private pages.
4. The four parts together, with the times and the memory of the platform
   sample.

## The sources

Three surveys of `julia-fork-threads`. The lines of `gf.c`, `stmtinfo.jl`,
`inlining.jl`, `jitlayers.cpp`, `aotcompile.cpp`, `staticdata.c`, `codegen.cpp`
and `julia.h` that this document names were read again after the surveys. The
lines of `reinfer.jl`, `abstractinterpretation.jl`, `optimize.jl`,
`typeinfer.jl`, `pipeline.cpp` and `staticdata_utils.c` were checked by the
name of the function only.

- The replace of a method and the walk: `src/gf.c`.
- What a caller holds of a callee: `Compiler/src/stmtinfo.jl`,
  `Compiler/src/ssair/inlining.jl`, `Compiler/src/abstractinterpretation.jl`,
  `Compiler/src/typeinfer.jl`, `Compiler/src/optimize.jl`,
  `Compiler/src/reinfer.jl`.
- How machine code reaches a callee: `src/codegen.cpp`, `src/jitlayers.cpp`,
  `src/aotcompile.cpp`, `src/staticdata.c`, `src/pipeline.cpp`.
