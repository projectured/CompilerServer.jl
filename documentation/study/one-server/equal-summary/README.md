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
  2. a list of the callers that hold a copy of a body, or a value from a run
     of a function at compile time;
  3. a step that keeps the other callers valid;
  4. a jump from the old machine code to the new machine code.
- **Part 2 has a gap in Julia, and the stored data closes it with a safe
  rule.** A caller records which code instance it used. It does not record how
  it used it. But the compiler runs a function at compile time only when the
  stored effects of the function permit that. So the stored data gives a list
  that is not too short.
- **Part 4 is the only part that writes machine code, and the second probe
  shows that it works.** The machine code of a caller holds the address of its
  callee. No step of Julia changes that address after the link. A jump of 14
  bytes at the old entry sends each kind of caller to the new code. It costs
  one private page of 4 kB.
- **The count of the first probe gives the size of the gain.** With the safe
  rule and equal summaries, 0.6 % to about 20 % of the method instances of the
  cone need new code, for the four changes of the platform sample. For the
  large change that is about 9,700 of 49,676. The time is not measured.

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
How much of that stays with a stop is not measured.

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
| The body | When it inlines the callee, or interprets its code at compile time | A copy of statements |
| The value of a run | When it runs the callee at compile time | A value. The value comes from each function that the run reaches. |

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

### The body and the value of a run

A caller reads more than the summary of a callee in five places:

- **Inline.** `resolve_todo` (`Compiler/src/ssair/inlining.jl:833`) takes the
  optimized source of the callee (`inlining.jl:871`) and copies it.
- **Constant propagation.** `const_prop_call`
  (`Compiler/src/abstractinterpretation.jl:1487`) infers the body again with
  the constant arguments. Its result is more exact than the summary.
- **Concrete evaluation.** `concrete_eval_call`
  (`abstractinterpretation.jl:1124`) runs the callee at compile time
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

A value of a run is different from a copy. The run of a callee reaches each
function that the callee calls. So the value can change when the body of a
function far below changes, also when each summary stays equal. The caller
names only the callee that it ran.

The compiler runs a callee, or interprets its code, only when the effects of
the callee permit it (`is_foldable`, `Compiler/src/effects.jl:308`, tested in
`_concrete_eval_eligible`, `abstractinterpretation.jl:1066`). The effects are a
stored field of the code instance.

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

Its cost is the inference of the code that gets new code.

### Part 2: the callers that hold a copy or a value

The rule is: a code instance needs new code when one of these is true.

- It is of a changed method.
- It holds a copy of the body of a code instance that needs new code.
- It holds a value from a run of a function of the cone, or of a changed
  method.
- It reads the summary of a code instance whose summary changed.

All other code instances keep their code. The rule needs to know which callers
hold a copy or a value. There are four ways.

| Way | What it does | Cost and block |
| --- | --- | --- |
| 2a. A record | The compiler writes a mark in `edges` before an entry: one mark for a copy and one for a value of a run. The five places write it. | The list is exact. A change in `Compiler/src`, and each reader of `edges` must step over the mark. The mark `PossiblyAmbiguous` is a model: its readers are in three files of `Compiler/src`. Each image must be made again to hold the marks. |
| 2b. The stored data | A caller needs new code when it names a method instance of a changed method, when it names code of the cone that the compiler can run, or when it holds a copy of code that needs new code. A copy shows in the debug information, or in a name of code with stored source. | No change of the compiler and no new image. The list is longer than the exact one. The count below gives its length. |
| 2c. Optimize again and compare | Each caller that names a code instance with new code is optimized again. The callers of an equal source stay. | Not correct alone. It does not find a value of a run: the caller names only the function that it ran, and the source of that function is equal. |
| 2d. Debug information only | The rule takes an inlined copy from the debug information. | Not correct. It does not find the other four places. |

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

## The first probe: the count of the code that needs new code

The probe changes only the script of the platform sample
([holder_tree.jl](../holder-tree/holder_tree.jl), `count_ended!` and
`count_cone!`). A compiler child counts after its apply. It reads only what
Julia stores now, and it takes each summary as equal. The records are
`named-1` and `cone-1` in
[record/equal-summary](../holder-tree/record/equal-summary/analysis.md).

### The callers that name a changed method

The first count is over the ended method instances that have machine code in an
image. These are the 13,514 of the large change.

| Change | Ended method instances | Of a changed method | That name a changed method in `edges` | Of them, with an inlined copy | With an inlined copy at each level |
| --- | ---: | ---: | ---: | ---: | ---: |
| B1 | 2,949 | 3 | 11 | 0 | 0 |
| B2 | 6,784 | 316 | 610 | 16 | 69 |
| W1 | 3,502 | 28 | 51 | 4 | 4 |
| W2 | 13,514 | 85 | 1,187 | 2 | 2 |

- For W2, 91 % of the ended callers name no changed method. They end only
  because a function that they use ended.
- Each caller that names a changed method names a method instance or a code
  instance of it. No caller names only the method.
- For B2, 69 callers hold an inlined copy of a changed method, but only 16 of
  them name it. The other 53 hold the copy through a function between them. So
  a rule that reads only the names of the changed methods is too short.

### The whole cone, with the safe rule

The second count is over each code instance that the apply ended, with or
without machine code. This is the cone. It is the code that a compiler child
writes today: 49,614 ended code instances for W2, and 49,755 in its file.

The count uses way 2b. A method instance of the cone needs new code when its
ended code names a changed method, names code of the cone that the compiler can
run, or holds a copy of code that needs new code.

| Change | Method instances of the cone | Of changed methods | That name a changed method | That name code that the compiler can run | One of the two | With the copies of the debug information | With the copies by stored source |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| B1 | 7,010 | 6 | 28 | 4 | 30 | 38 | 38 |
| B2 | 20,755 | 517 | 2,823 | 0 | 2,823 | 2,876 | 2,876 |
| W1 | 8,379 | 66 | 87 | 36 | 87 | 87 | 87 |
| W2 | 49,194 | 482 | 5,624 | 3,280 | 7,781 | 8,913 | 9,205 |

The code that needs new code is the second column and one of the last two
columns together:

| Change | Needs new code | Of the cone and the changed methods | Share |
| --- | ---: | ---: | ---: |
| B1 | 44 | 7,016 | 0.6 % |
| B2 | 3,393 | 21,272 | 16.0 % |
| W1 | 153 | 8,445 | 1.8 % |
| W2 | 9,395 to 9,687 | 49,676 | 18.9 % to 19.5 % |

The two numbers of W2 are the two ways to find a copy, each alone. A list with
both has at most 10,819 method instances (21.8 %).

Over the 13,514 ended method instances of W2 with machine code in an image, the
same rule gives 1,913 (14.2 %): 85 of changed methods and 1,828 callers.

What the count shows:

- **A stop with no change of the compiler keeps about 80 % to 99 % of the
  cone.** The large change keeps the least.
- **The value of a run costs the most.** For W2, the cone has only 51 code
  instances that the compiler can run. But 3,280 callers name one of them or
  one of a changed method. The rule takes each of them, because the stored
  data does not say which caller ran the function.
- **A record can only shorten the list.** Its gain is the difference between
  the list of way 2b and the exact list. The exact list is not known. Its lower
  limit over the ended method instances of W2 is 87 of 13,514.
- **The two ways to find a copy agree for three changes.** For W2 they differ:
  8,913 with the debug information, 9,205 with the stored source. Over the
  ended method instances the order is the other way: 1,828 and 1,804. So no
  one of the two holds the other, and a safe list takes both.

The limits of the count:

- It takes each summary as equal. A changed summary adds the callers that read
  it.
- The time of a compiler child for this code is not measured. The count is of
  method instances, not of seconds.
- A copy from a result of constant propagation has no stored source at its
  callee. The count finds it only through the debug information.

## The second probe: the jump

The probe is one script and two small packages ([jump](jump/jump_probe.jl)).
It needs no change of Julia: the script writes the fields and the bytes. The
record is [jump-2.txt](jump/record/jump-2.txt).

The function `rate(x) = x * 3.14` of a package image gets the body `x * 3.15`,
and then `x * 3.16`. Four callers have machine code before the first change.
The table gives the value of each caller for the same arguments.

| Caller | Its call of `rate` | Before | Valid again, no jump | With the jump | After the second change |
| --- | --- | ---: | ---: | ---: | ---: |
| `price` | A direct call in the image of `rate` | 6.28 | 6.28 | 6.30 | 6.32 |
| `total` | Calls `price` | 7.28 | 7.28 | 7.30 | 7.32 |
| `cost` | A thunk and a slot, from another image | 5.14 | 5.14 | 5.15 | 5.16 |
| `jit_cost` | Code of the JIT, made before the change | 1.14 | 1.14 | 1.15 | 1.16 |
| `jit_cost_2` | Code of the JIT, made after the first change | | | | -98.84 |

What the probe shows:

- **The walk ended the four callers, and the old code of `rate` stayed
  valid.** This is what the source says.
- **The test of part 1 passed.** Each field of the summary of the new code is
  equal to that of the old code, and the form of the call is the same.
- **A caller that is valid again calls the old machine code.** The third column
  holds the old values. This is the need for part 4.
- **With the jump, each caller gives the new value and keeps its code.** No
  caller got a new code instance or a new entry.
- **The write costs one page.** The script writes 14 bytes through
  `/proc/self/mem`. The page of the old entry was a page of the file, and it is
  a private copy of 4 kB after the write. A second write to that page adds
  nothing. A write to the code of the JIT adds nothing: its page is private
  before.
- **A later change finds the kept callers.** The step that makes a caller valid
  again puts it in the list of the callers of the new method instance. The
  walk of the second change ended each caller again. A jump at each older
  entry then sends the calls to the newest code.
- **The jump has room.** Each function of the test image starts at a multiple
  of 16 bytes, and the least distance between two functions is 32 bytes.
- **The fields of the old code instance did not change.** Its entry for a call
  with boxed arguments calls the old machine code, and so it goes through the
  jump.

The limits of the probe:

- One thread, and no code of the test packages ran at the moment of a write.
- One processor type (x86-64) and one system (Linux).
- The new code is code of the JIT. In the tree of holders it comes from a file
  of changes. The jump needs only its address.
- A callee with no machine code is not in the probe. A caller reaches it
  through `jl_invoke`, and that case needs the write of the fields.
- A fork after the write is not in the probe.
- The file of an image that was written a moment before shows its pages as
  private in `/proc/self/smaps`. The state of the page comes from
  `/proc/self/pagemap`.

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
- A function whose machine code is shorter than the jump, in a large image.
  In the test image each function has 16 bytes or more.
- The write to a page of code of an image on a system that forbids it.
- An image for more than one processor target. It has clones of each function
  (`llvm-multiversioning.cpp`).
- A group of functions that call each other, and its summary.
- An opaque closure, a generated function, and a call with `invoke`.
- The memory that the old code instances keep.
- The equality of two values of `analysis_results`.

## The probes that this study proposes next

The count and the jump are done. Two probes stay.

1. The stop with the stored data: the parts 1, 3 and 4 with way 2b, in a
   compiler child and in a holder. The compiler does not change. The platform
   sample gives the times and the memory, and a compare of typed code, as in
   P5, checks the list. The second probe did each part from a script, so this
   probe can start with no change of Julia.
2. The record of way 2a. It needs a change in `Compiler/src` and new images.
   It is useful only when the list of way 2b is too long.

## The sources

Three surveys of `julia-fork-threads`, two runs of the platform sample
(`named-1`, `cone-1`), and one run of the probe of the jump (`jump-2`). The lines of `gf.c`, `stmtinfo.jl`,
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
