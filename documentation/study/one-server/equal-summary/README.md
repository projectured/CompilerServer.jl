# The stop of a change at an equal summary

A method gets a new body. Its result type and its effects stay the same. Which
code must Julia make again? This study reads the source of Julia to answer that
question, and three probes test the answer.

The tree is `julia-fork-threads`: Julia 1.14 with the changes of the compiler
server. Each line number in this document is a line of that tree. The stop in
the tree of holders runs on four branches of that tree: `read-trace`, whose
compiler writes a trace of its reads, `current-code`, which adds a rule for the
callers of the current world (section "The change of Julia"), and
`atomic-copies` and `generated-bodies`, whose compilers write more entries into
the trace (section "The rules of D6, D7 and N6").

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
  large change that is about 9,700 of 49,676.
- **The third probe made the stop in the tree of holders, and it halves the
  time of a change.** The compiler writes a trace of its reads, and the list of
  part 2 comes from it: 922 of 49,837 method instances for the large change. The
  last result of the large change comes 18.1 to 18.2 s after the edit, against
  35.4 to 35.5 s. The peak of memory after the edit is 2,793 to 3,129 MB,
  against 5,613 to 5,889 MB.
- **The kept code is not proved correct, but each door that an audit found
  has a rule.** No summary differs for the kept method instances, and each test
  part passes. But a compare of the old source with a new source is not exact,
  because the stock compiler does not make one source for one method instance.
  The audit read each place that reads a callee, and found five doors. Probes
  show two of them. A caller can hold the value of the exception of a callee.
  And kept code that is compiled after the change runs the old body of a callee
  that had no machine code. The rules over the stored data close four doors in
  the stop. With the rules for two places that are not sure, they take away 15
  kept method instances of the large change.
- **A change of Julia closes the fifth door, and it costs nothing that the
  measure shows.** A caller of the current world that asks for an instance of a
  replaced method, or for ended code, gets the current code. A caller of an old
  world keeps the behaviour of stock. With it, no part and no load makes an old
  body, and the stop keeps the same code: 48,900 method instances of the large
  change. The last result of the large change comes 18.3 to 18.5 s after the
  edit. A call through the rule costs 13 to 143 ns, against 2 to 6 ns for a
  call of new code. The change is local.
- **Three places that were not sure now have a check or a read, and the checks
  cost nothing in the sample.** At each load, the stop compares the whole form
  of the entry of the old and the new code (N3), and the refined result as an
  object (N5). In the sample, neither check refuses a member, and the stop keeps
  the same 48,900 method instances of the large change. A read of LLVM 23.1.4
  and a probe show that no pass and no option of the tree changes the entry of
  a code instance (N4).
- **The read of the places that the audit did not read found two more doors,
  and a probe shows each.** A generated body keeps the expansion of a macro of
  an old world (D6). After a change of the macro and of a callee with an equal
  summary, stock gives 100 and the stop gives 1. In an image, a pass of LLVM
  copies a callee of the function of an atomic modify into the caller, with no
  trace entry (D7). One more case is not sure (N6).
- **The rules of D6, D7 and N6 are in the stop, and they keep the bars.** The
  compiler writes each body that a generator gave, and after a change the stop
  runs the generator again and compares. The compiler also names each callee
  that the pass of an atomic modify can copy. New code of a file that names a
  member with no jump ends at the load. Each probe gives the result of stock.
  In the platform sample, the stop keeps the same code as before the rules, and
  the last result of the large change comes 18.8 to 18.9 s after the edit.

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
The third probe measures what stays with a stop: 11.4 s.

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
(`holder_tree.jl` of the [tree probe](../holder-tree/README.md), `count_ended!` and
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

## The third probe: the stop in the tree of holders

The plan is `plan/done/a-change-stops-at-an-equal-summary-in-the-tree-of-holders.md`.
The probe is `stop.jl` in [holder-tree](../holder-tree/README.md). It runs the
platform sample with the four parts of the stop, in each compiler child and in
each holder.

### The compiler writes the trace

The probe uses way 2a, the record of the read. The branch `read-trace` of the
Julia fork has three commits, and none is pushed:

- `b3e9d391a0`: a code instance stores a trace (`Base.Compiler.ReadTrace`)
  beside its escape facts, in `analysis_results`. The trace names each callee
  with a copy of its body, and each callee with a value of a run at compile
  time. Work with no code instance of its own counts as a copy: an inference
  with constant arguments, and an interpretation of a body.
- `b6021b5517`: a code instance that gets the machine code of a second source
  takes the reads of that source.
- `7affc5401f`: an image keeps the inferred code of a requested method instance
  that it compiles as another instance. Without it, the file of a child lacks
  the new code of most members of the list, and a holder can not test their
  summary.

The compiler tests of the branch give 558,528 pass, 50 broken and 0 fail. The
package files of the platform have 146,489,876 bytes with the branch.

### The list

A method instance of the cone is in the list, and gets new code, when its ended
code:

- is of a changed method, or has no trace;
- holds a value of a callee that is in the cone or is of a changed method;
- holds a copy of code of a member of the list;
- is of a method that has no method in its place, names a binding that the
  change set, or has a call that can find a method that the change added;
- is in no image. A holder made such code in memory. The file of a child gets a
  copy of it, and the stock check of a holder refuses that copy. Its body did
  not change, so a caller with a copy of it is not in the list for that copy.

The other method instances of the cone are kept. A kept method instance ends
again when the test of the summary fails for a member that it names.

| | B1 | B2 | W1 | W2 |
| --- | ---: | ---: | ---: | ---: |
| The cone, with no instance of a changed method | 7,010 | 20,784 | 8,379 | 49,355 |
| The list | 6 | 2,776 | 102 | 922 |
| Of a changed method | 6 | 517 | 66 | 482 |
| With a copy | 0 | 2,205 | 36 | 273 |
| With a value | 0 | 4 | 0 | 0 |
| With a call that can find another method | 0 | 10 | 0 | 22 |
| In no image | 0 | 40 | 0 | 145 |
| Kept | 7,010 | 18,525 | 8,343 | 48,915 |
| Members that the test compares | 6 | 2,262 | 71 | 765 |
| The test fails, in the child and in the holder | 0 | 0 | 0 | 0 |
| Jumps that the holder writes | 1 | 402 | 31 | 205 |
| Pages that the jumps make private | 1 | 185 | 23 | 185 |

The safe rule of the first probe gave about 9,700 for W2. The trace gives 922.

### The measure

Two runs with the stop: `stop-s6a` with an empty store, and `stop-s6b` with
that store full. Each ran alone on the machine. The runs with no stop are
`stop-s2a` and `stop-s2b`, with the same Julia. The base is `stop-s1a` and
`stop-s1b`, with the Julia of `fork-threads`. Where a cell has two numbers with
"and", the first is the run with the empty store. 1 MB is 1,024 kB.

| The measure | The stock way | The base | The trace, no stop | The stop |
| --- | --- | --- | --- | --- |
| The edit to the last result, small change (W0) | 56.4 s | 1.9 s | 1.9 s | 2.1 s |
| The same, medium change (W1) | 26.1 s | 17.5 to 18.1 s | 17.4 to 17.6 s | 7.9 to 8.1 s |
| The same, large change (W2) | 113.9 s | 34.3 to 35.1 s | 35.4 to 35.5 s | 18.1 to 18.2 s |
| The three worktrees are ready | 284.6 s | 83.3 and 12.7 s | 86.8 and 12.5 s | 58.6 and 13.0 s |
| The peak of the sum of Pss in the setup | 8,613 MB | 7,501 and 2,868 MB | 7,534 and 3,308 MB | 7,737 and 2,729 MB |
| The peak of the sum of Pss after the edit | 12,033 MB | 5,839 to 5,990 MB | 5,613 to 5,889 MB | 2,793 to 3,129 MB |
| The sum of Pss at rest, 2 s after the last worktree is ready | 8,585 MB | 744 to 911 MB | 810 to 973 MB | 1,002 to 1,015 MB |
| The processor time of the setup | 946 s | 376 and 23 s | 380 and 23 s | 251 and 23 s |
| The processor time after the edit | 301 s | 198 to 200 s | 195 to 199 s | 40 to 41 s |

The stop is better than the runs with no stop in the time of a change, in the
peak after the edit and in the processor time. It is not better at rest: the
sum of Pss is 29 to 205 MB higher than in the runs with no stop. The cause is
not examined. Each of the 46
runs of a part passed in each run, with 1,902 passed checks and no failure.

The compiler children, with no stop (`stop-s2a`) and with the stop
(`stop-s6a`):

| The child of | Time | Processor time | Peak | Code instances of its file |
| --- | --- | --- | --- | --- |
| B1 | 11.4 s, then 2.1 s | 33.4 s, then 2.4 s | 2,339 MB, then 866 MB | 8,234, then 1,106 |
| B2 | 21.8 s, then 3.9 s | 99.1 s, then 5.8 s | 4,611 MB, then 1,107 MB | 22,786, then 4,366 |
| W1 | 11.8 s, then 2.1 s | 32.6 s, then 2.5 s | 1,904 MB, then 862 MB | 9,626, then 1,135 |
| W2 | 29.0 s, then 11.4 s | 147.4 s, then 23.4 s | 5,186 MB, then 2,000 MB | 49,755, then 1,937 |

In the child of W2, inference needs 2.1 s of the 11.4 s. The exit and the rest
need 10.5 s, for 1,937 code instances. The study
[holder-tree](../holder-tree/README.md), "The exit of a compiler child", shows
what the exit does: one partition of LLVM holds one large test function. A
holder computes the list of W2 in 0.4 to 0.5 s and keeps the code in 0.1 to
0.2 s.

### The check of the kept code

A run with the option `--check-stop` makes the list and then does not keep. The
child infers the whole cone again, and compares each kept method instance with
its old code: the summary, and the optimized source when the old code has
stored source.

| | B1 | B2 | W1 | W2 |
| --- | ---: | ---: | ---: | ---: |
| Kept method instances | 7,010 | 18,496 | 8,343 | 48,764 |
| With an old stored source | 3,502 | 7,969 | 3,738 | 13,883 |
| A different summary | 0 | 0 | 0 | 0 |
| A different source, 16 inference threads, three runs | 0 | 1 | 0 | 6, 6 and 12 |
| A different source, 1 inference thread | 0 | 1 | 0 | 6 |

No difference comes from the change. The number changes between runs with equal
input. The one difference of B2 has the reverse direction in W2. And in each
difference, the statements that differ come from a callee that the change did
not touch.

The cause is in the stock compiler. The source that inference makes for a
method instance depends on where the code of a callee comes from: from the same
inference run, or from the cache. Two places do this:

1. `const_prop_methodinstance_heuristic` in
   `Compiler/src/abstractinterpretation.jl`. Inference gives the constant
   arguments of a call to the callee only when it has the local result of the
   callee, and it has that result only when the same run inferred the callee.
   An example: `_is_no_edit(operation)` calls
   `all(_is_no_edit, operation.operations)`. With the constant function, its
   code calls `Base._all(_is_no_edit, ...)`. Without it, its code calls the
   keyword body of `all`. Both are correct. This place gives 7 of the 12 method
   instances.
2. `retrieve_ir_for_inlining` for a local result, in
   `Compiler/src/ssair/inlining.jl`. The inline step runs `cfg_simplify!` on a
   local result before the copy, and it copies a stored source as it is. The
   two sources then have equal statements in another order of the blocks. This
   place gives the other 5.

So this check is not exact. It can not tell a read that the trace lacks from
this property of the compiler. What the runs show is less than a proof: each
summary is equal, each difference has a cause that is not the change, and each
part passes with the kept code. An exact check needs a compiler that makes one
source for a method instance, from the cache or from a local result. That is a
change of the two places, and a new build of each package file.

## The audit: each place that reads a callee

The kept code is correct when the program gives the same results with it as
with code that is all compiled again. Three statements give that:

1. **The trace is complete.** A caller that holds a copy of a body, or a value
   of a run, has a trace entry for it.
2. **The summary is complete.** A caller with no entry took only facts that
   the test compares.
3. **The machine code takes no more.** The code generator and LLVM read no
   more of a callee than inference did, and each call from kept code reaches
   the new code.

The audit lists each place that reads a callee: in the compiler, in the code
generator, in the passes of LLVM and in the runtime. It changes no code. Its
tree is `julia-read-trace` at `7affc5401f`, and the line numbers of this
section are lines of that tree. Three surveys gave the places. Each door, and
each place that a result below rests on, was read again after the surveys. The
other lines of the tables are from the surveys. The source of LLVM is not in
the tree. What a pass of LLVM does with a body is from knowledge of LLVM, and
not from its source.

Each place has one class:

- **summary**: it reads a field that the test compares.
- **trace**: it takes a body or a value, and it writes a trace entry.
- **choice**: it reads more than the summary only to decide. The decision
  gives a copy with an entry, or a plain call.
- **run time**: the machine code reads at run time. The jump or the lookup
  then gives the new code.
- **door**: the caller takes more than the summary with no entry, or kept code
  reaches old code.
- **not sure**: the read gave no answer.

### The result of the audit

**The audit found five doors. None is a read of the code generator or of
LLVM.** Two
are in the compiler, one is in the runtime, and two are in the rule of the
probe (`stop.jl`). Probes show the first door and the third door. The other
three are read in the code, and no run shows them. The audit is not a proof:
five places stay "not sure", and some lines were not read. Later work gave
each of the five places a rule, a check or a read (section "The places that are
not sure"). The read of the places that the audit did not read found two more
doors, D6 and D7, and D7 is in a pass of LLVM.

| | The door | The place | The evidence |
| --- | --- | --- | --- |
| D1 | A caller takes the value of the exception of a callee | `typeinfer.jl:1424`, 1525, 1283 | a probe |
| D2 | A caller takes facts from a frame that leaves no code instance | `typeinfer.jl:1397-1419`, `stop.jl:266` | read |
| D3 | Kept code calls a changed method by its old method instance | `codegen.cpp:6250-6254`, 6272, 7836; `gf.c:4368`, 4698; `typeinfer.jl:2272` | a probe, for kept code that is compiled after the change |
| D4 | A generated function with a generator of its own | `typeinfer.jl:1055`, `method.c:848-872` | read |
| D5 | A jump that the holder does not write | `stop.jl:535-586` | read; the count is 0 in each run |

**D1. The value of the exception.** When one inference run infers a caller and
its callee, the caller gets the exception result of the callee as inference
has it (`_schedule_edge_infer_task!`). That result can be a constant:
`throw(ProbeError(1))` gives `Const(ProbeError(1))` (`abstract_throw`,
`abstractinterpretation.jl:2680`). The handler of the caller then has that
constant (`abstract_eval_the_exception`, line 3879), and the compiler folds the
code of the handler on it. The code instance of the callee stores only the type
(`typeinfer.jl:202`), and the test compares that type. `add_callee_read!`
writes no entry for this result (`stmtinfo.jl:249`).

The probe `trace/exct_probe.jl` shows the read. `thrower(x)` throws
`ProbeError(1)` for a positive `x`. `catcher(x)` calls it in a `try`. It
returns `:one` when the code of the caught exception is 1, and a string when
not. The output is in `holder-tree/record/equal-summary/audit-exct`.

| | The callee is a frame of the run of the caller | The callee is stored first |
| --- | --- | --- |
| The summary of `thrower(::Int64)` | `Int64`, exception `ProbeError` | the same |
| The result type of `catcher(::Int64)` | `Union{Nothing, Symbol}` | `Union{Nothing, String, Symbol}` |
| The trace entry of `catcher` for `thrower` | none | none |

In the first column, the code of `catcher` holds the value 1 from the body of
`thrower`. A new body that throws `ProbeError(2)` has an equal summary. So the
stop keeps `catcher`, and it returns `:one` where new code returns the string.
The probe does not run the stop on this case. The door needs a handler that
can get one constant exception only: two different exceptions merge into a
type. This is also a third place where the source of a method instance depends
on where the code of a callee comes from (see "The check of the kept code").

**D2. A fact from a frame that leaves no code instance.** A frame with a result
that inference cut short leaves no code instance. Its caller keeps the facts of
the frame, and the edges of the caller name the method instance
(`needs_mi_edge`, `typeinfer.jl:1419`; `method_match_edge`, `stmtinfo.jl:404`).
`compute_stop` puts a method instance of a changed method into the list only
when it has a code instance (`stop.jl:266`), and `test_summaries!` tests only
the members of the list. So a caller of such a method instance stays kept with
no test.

**D3. A call with the old method instance.** The machine code of a caller
holds the method instance of the callee as a constant in three cases. The call
needs the type parameters (`codegen.cpp:6250-6254`). The statement names a method
instance and not a code instance (line 6272; `compileable_specialization`,
`ssair/inlining.jl:786-794`). Or the callee had no machine code at the link
(`emit_tojlinvoke`, `codegen.cpp:7836`). The call then goes through
`jl_invoke`, which looks in that method instance for a valid code instance with
machine code (`jl_method_compiled_callptr`, `gf.c:4368`).

A changed method has a new method instance. The code instances of the old one
stay valid, because the walk ends only the callers. When one of them has
machine code, the call goes to the old entry, and the jump gives the new code.
When none has, the runtime compiles the old method instance, which has the old
body (`jl_compile_method_very_internal`, `gf.c:4698`). No step tests that its
method is the method that dispatch finds. The holder tests the machine code of
a member only when the member has old machine code (`stop.jl:484`).

The probe `trace/old_instance_probe.jl` shows the door for kept code that is
compiled after the change. Each case has a callee with the body `x`, which
gets the new body `x * 100`, and a caller that returns two times the result
for the argument 1: 2 with the old body, 200 with the new body. In each case
the summary of new code of the callee is equal to the summary of its old
code. The mode `keep` makes the ended code of the caller valid again, as
`keep!` does, and it writes no jump. The mode `forward` is in "The forward"
below. The output is in `holder-tree/record/equal-summary/audit-old-instance`.

| The case | The caller at the change | The old method instance of the callee at the change | Stock | With the keep |
| --- | --- | --- | --- | --- |
| `ran` | machine code with a direct call, which ran | machine code | 200 | 2 |
| `compiled` | machine code with a direct call, which did not run | machine code | 200 | 2 |
| `dispatch` | machine code with a call through dispatch | no machine code for the types of inference | 200 | 200 |
| `later` | stored source with a direct call, no machine code | no machine code | 200 | 2 |

In the mode `keep`, the caller has one code instance after its call: the kept
code ran.

The cases `ran` and `compiled` are not the door: the old method instance has
machine code, so the holder writes a jump, and the second probe shows that
the jump gives the new code. In the case `dispatch`, the caller names the
callee in its edges, and its call finds the new method. The case `later` is
the door. The old method instance has no machine code at the change, so the
holder has no entry for a jump. The first call of the caller compiles its kept
source, and the caller returns 2. After the call, the old method instance has
machine code: the compile of a caller gets the source of a callee with no
source by a new inference of its method instance (`add_codeinsts_to_jit!`,
`typeinfer.jl:2272`), and that method instance is the old one.

The probe also calls the runtime with each old method instance of the callee
(`jl_invoke`), as machine code does that holds the method instance. In the
modes `stock` and `keep`, each call returns the result of the old body, also
for an old method instance with no machine code. So the call itself is shown.
The probe does not show kept machine code that makes this call. One process
does not make that state for a
direct call: the compile of a caller also compiles each callee that it calls
directly (the case `compiled`). The tree of holders can make it, because a
file of changes gives no machine code to a code instance of another image.

**D4. A generator of its own.** A generator that is not the standard one gets
the inference world. It can read methods, and it can store edges in its result
(`jl_code_for_staged`, `method.c:848-872`). Inference adds these edges to the
edges of the code instance (`compute_edges!`, `typeinfer.jl:1055`). So the
generated function is in the cone of what its generator read. It has no trace
entry for that read, because the compiler did not do the read. The stop keeps
it when the summary is equal, but its body can come from the body of that
callee.

The standard generator of `@generated` is not a door. It runs in the world of
the definition of its method (`method.c:805`), and it stores only bindings
(`base/expr.jl:1856-1866`). A change of a function that it calls does not reach
the generated code, with the stop and without the stop.

**D5. A jump that the holder does not write.** `write_jumps!` writes no jump
when the old entry is not at a multiple of 16 bytes, or when the write fails.
It counts the case, and the callers stay kept. They then run the old code. Both
counts are 0 for each holder of the runs `stop-s4h`, `stop-s6a` and `stop-s6b`.

`write_jumps!` also writes one jump for each member, at its first old code
instance with machine code (`find_machine_code`, `stop.jl:67`). The link can
bind a caller to each equal code instance of a method instance
(`findCompatibleCI`, `jitlayers.cpp:2732`; `jl_get_ci_equiv_range`,
`aotcompile.cpp:1071`). So a member with two such code instances keeps one old
entry with no jump. The run `rule-4` counts these members (see "The count of
what each rule takes away").

### The compiler

| The place | What it reads of the callee | The class |
| --- | --- | --- |
| `return_cached_result`, `typeinfer.jl:1250` | the result type with the constant, the type of the exception, the effects, the worlds | summary |
| `lookup_cached_edge`, `typeinfer.jl:1313-1321` | the cost of the stored source, to give the source to the inline step | choice |
| `_schedule_edge_infer_task!`, `typeinfer.jl:1402-1431`; `typeinf_edge`, line 1525 | the result and the effects of a frame of the same run | summary |
| the same two places, and `return_cached_result` for a local result, line 1283 | the exception result of that frame | **door D1** |
| `_schedule_edge_infer_task!`, lines 1397-1419 | the facts of a frame with no code instance | **door D2** |
| `MethodCallResult`, `typeinfer.jl:1338-1351` | the effect override of the method, and whether the call is in a recursion group | summary; not sure for a recursion group (N1) |
| `const_prop_methodinstance_heuristic`, `abstractinterpretation.jl:1361` | the source of a local result, the inline mark of the method | choice |
| inference with constant arguments, `const_prop_call`, `abstractinterpretation.jl:1488` | the body | trace: copy (`stmtinfo.jl:250`) |
| `concrete_eval_call`, `abstractinterpretation.jl:1124-1150` | a run at compile time | trace: value (`stmtinfo.jl:255`) |
| `semi_concrete_eval_call`, `abstractinterpretation.jl:1403` | the stored source, which the compiler interprets | trace: copy (`stmtinfo.jl:260`) |
| `concrete_eval_invoke`, `ssair/irinterp.jl:17-50` | the effects; then a run, or the stored source | summary; trace: value (line 22), copy (line 38) |
| `abstract_invoke` for a code instance that the program names, `abstractinterpretation.jl:2541-2568` | the result type, the type of the exception, the effects | summary |
| `return_type`, `tfuncs.jl:3661` | what the call that it infers reads | the edges and the entries of that call |
| the recursion relation of a method, `abstractinterpretation.jl:847` | a run of a function of the program, to limit a signature | choice; no edge, as stock |
| `resolve_todo`, `ssair/inlining.jl:864-872` | the source, for the inline step | trace: copy |
| `semiconcrete_result_item`, `ssair/inlining.jl:1511` | the interpreted source | trace: copy |
| `handle_modifyop!_call!`, `ssair/inlining.jl:1597` | nothing here: the code generator copies the body later | trace: copy |
| `try_inline_finalizer!`, `ssair/passes.jl:1628-1655` | the source of a finalizer | trace: copy |
| `handle_finalizer_call!`, `ssair/inlining.jl:1604-1614` | the effects of a finalizer, to remove it | summary; it adds the edges and the entries of the call |
| `src_inlining_policy`, the inline marks, the inline cost | the cost of a source | choice |
| a constant in place of a call: `get_local_code`, `ssair/inlining.jl:802-812`; `inline_const_if_inlineable!`, line 1677; `ci_get_source`, `typeinfer.jl:1738` | the constant result, the effects | summary |
| `GetNativeEscapeCache`, `optimize.jl:721-741` | the escape facts, the effects | summary |
| `compute_edges!`, `typeinfer.jl:1055-1062`; `get_staged`, `utilities.jl:83` | what a generator read | **door D4** for a generator of its own |
| `collectinvokes!`, `typeinfer.jl:2116`; `ci_has_source`, line 1713 | whether a callee has source or machine code | choice of what to compile |
| `add_codeinsts_to_jit!`, `typeinfer.jl:2296`; `compile!`, line 2397 | a second source for one code instance | trace: the code instance takes the reads of that source |

A read that is inside another read keeps its entry. Inference with constant
arguments and the interpreter put their edges and their entries into a local
proof (`const_prop_inference_proof`, `abstractinterpretation.jl:1458`;
`ssair/irinterp.jl:42-48`). `compute_read_trace` reads each proof of the
caller (`stmtinfo.jl:274-318`).

The compiler runs code of the program at compile time in three places only:
`concrete_eval_call`, `concrete_eval_invoke`, and the recursion relation. A
search for `_call_in_world_total` in `Compiler/src` gives these places and no
other. A generator is a fourth run, in the runtime.

A run at compile time can reach code that no edge names: a call that inference
did not resolve, in a function whose effects the program declares. Stock has
the same gap, because its walk follows the same edges.

### The code generator

| The place | What it reads of the callee | The class |
| --- | --- | --- |
| `emit_invoke`, `codegen.cpp:6244-6245` | whether the code instance returns a constant, and the constant | summary: inference sets that state from the constant result and the effects (`typeinfer.jl:126-129`, 537; `gf.c:742-744`) |
| `uses_specsig`, `codegen.cpp:3388`; `get_specsig_function`, lines 8934-9124 | the result type and the signature, for the form of the call and for `NoReturn` | summary, and the signature of the method instance |
| `emit_call_specfun_other`, `codegen.cpp:5993` | it gets the effects and does not read them | no read |
| `get_call_target`, `jitlayers.cpp:244` | a name to link | run time: the entry |
| `emit_invoke` with the method instance as a constant, `codegen.cpp:6250-6254`, 6272; `emit_tojlinvoke`, line 7836 | nothing at compile time | run time: the lookup; **door D3** for a changed method |
| `emit_modifyhelper`, `codegen.cpp:7764-7830`; `emit_always_inline`, lines 11078-11145 | the stored source of the function of an atomic modify, which it compiles into the module of the caller | trace: copy (`ssair/inlining.jl:1597`) |
| `emit_invoke_modify`, `codegen.cpp:6285-6323`, for the other forms | the code instance as a constant | run time |
| the adapters between two forms of a call, `codegen.cpp:8132-8216`; `jl_jit_abi_converter_impl`, `jitlayers.cpp:326-376` | the result type, the signature, the constant result, the entry | summary, and the entry |
| the wrapper of `@cfunction`, `codegen.cpp:8259-8266` | nothing at compile time; it compares the world at each call | run time: the lookup |
| `get_oc_function`, `codegen.cpp:7186` | the result type and the entry of the code of an opaque closure | summary, and the entry |
| the link of a call, `jitlayers.cpp:2603-2783`, `aotcompile.cpp:1115-1210`; the thunk through a slot, `aotcompile.cpp:964-1046` | the entry of the code instance, or of an equal one | run time: the entry; see D5 for the equal one |

The copy of the function of an atomic modify is the only body that the code
generator reads. Only `emit_modifyhelper` asks for it (`codegen.cpp:7824`). The
inline step writes the copy entry when it makes the `:invoke_modify` statement,
and no other place makes that statement from a call.

The summary gives the form of the call. Whether the code instance returns a
constant comes from the constant result and the effects. The prototype comes
from the result type and from the signature of the method instance, and a
member of a changed method gets the method instance with an equal signature
(`find_new_instance`, `stop.jl:92`). The holder also compares the flag of a
specialized signature.

### The passes of LLVM

| The place | What it does with the body of a callee | The class |
| --- | --- | --- |
| The pipeline, `pipeline.cpp` | It has no inline pass but `AlwaysInlinerPass` (line 657), no pass that derives an attribute from a body, and no alias analysis of globals | no read |
| `AlwaysInlinerPass` | It inlines the helper of an atomic modify, the only function with that attribute (`codegen.cpp:7783`) | trace: copy |
| `ExpandAtomicModifyPass`, `llvm-expand-atomic-modify.cpp:369` | It inlines the function of an atomic modify, and in an image also callees of that function | trace: copy for the function; **door D7** for its callees (the read of the unread places) |
| The attributes of a function of a code instance | They come from the types and from the result type (`NoReturn`, `codegen.cpp:9118`). No attribute says that the function has no effect, that it returns, or that it does not throw | summary |
| The partitions of an image, `aotcompile.cpp:683-687`, 2282-2286 | A function of another partition is a declaration. Its body stays only with an inline attribute, which only the copies of an atomic modify have | trace: copy |
| `GlobalOptPass`, `pipeline.cpp:361`, 417 | It can change the form of the call of a function that is internal and whose address no code takes | no read: it changes no entry (the read of N4 below) |
| `MultiVersioningPass`, `pipeline.cpp:395` | In an image for more than one processor target, it selects a clone by the body of the callee | not examined |
| The back end | No option for work across functions is set in the tree | no read: the options are off (the read of N4 below) |

So in a module that holds the caller and the callee, no pass reads the body of
the callee for the caller, apart from the atomic modify. For the atomic modify,
the copy of a callee of the function has no trace entry (door D7).

### The read of N4: the passes and the entry of a code instance

The read covers LLVM 23.1.4 of the branch `julia-23.1.4-1` of
`JuliaLang/llvm-project`, and the JIT path of the tree `julia-current-code`.
Each pass of the table sees more than one function. The question is whether it
can change the entry of the function of a code instance: its calling convention
or its type.

| The pass or the option | What it can change at a function | Does it change an entry of a code instance? |
| --- | --- | --- |
| `ForceFunctionAttrsPass`, `pipeline.cpp:339` | It adds or removes the attributes that the options `-force-attribute`, `-force-remove-attribute` and `-forceattrs-csv-path` name (`ForceFunctionAttrs.cpp:21-41`) | No. The runs set none of these options |
| `ConstantMergePass`, `pipeline.cpp:342` | It merges global variables only (`ConstantMerge.cpp:159`, 202) | No |
| `GlobalOptPass`, `pipeline.cpp:361`, 417 | It changes the calling convention to `fastcc` or `coldcc`, and removes `inalloca`, `preallocated` and `nest` (`GlobalOpt.cpp:1932-2050`). Each change needs local linkage and an exact definition (lines 1986-1990). A change of the convention also needs the C convention or `X86_ThisCall`, no `musttail` call, and no taken address (`hasChangeableCCImpl`, lines 1715-1742). It also deletes a function that nothing uses, removes blocks that no path reaches, and sets `unnamed_addr` | No. A specialized entry has the convention `swiftcc`, because `gcstack_arg` is 1 by default (`init.c:670`; `codegen.cpp:9149-9150`). In an image, the table `jl_fvars` takes the address of each entry before the passes (`aotcompile.cpp:1392-1404`, 2390). In the JIT, each entry has external linkage (`codegen.cpp:8862`, 9128). Julia sets none of the three attributes on an entry |
| `StripDeadPrototypesPass`, `pipeline.cpp:394` | It deletes a declaration that nothing uses (`StripDeadPrototypes.cpp:29-35`) | No. It deletes no definition |
| `GlobalDCEPass`, `pipeline.cpp:418` | It deletes a global that nothing uses | No. In an image, `jl_fvars` uses each entry. In the JIT, each entry is external |
| `AlwaysInlinerPass`, `pipeline.cpp:657` | It inlines a function with the attribute `alwaysinline` (`AlwaysInliner.cpp:103-121`) | No. Julia sets that attribute only on the helper of an atomic modify (`codegen.cpp:7783`), which is the class "trace: copy" above |
| The call-graph passes of a plugin, `pipeline.cpp:377-390` | Each pass that a plugin registers | No. Julia registers none (no `register...EPCallback` in `src/`), so the pipeline walks no call graph |
| The allocation of registers across functions (IPRA) | A caller uses the registers that its callee does not change (`-enable-ipra`, `TargetPassConfig.cpp:61`, 621-628) | No. The option is off by default (`TargetOptions.h:131`), x86 does not turn it on (`X86TargetMachine.h` has no `useIPRA`), and Julia does not set it |
| The machine outliner | It moves equal sequences of instructions into new functions (`TargetPassConfig.cpp:1244-1250`) | No. x86 allows it (`X86TargetMachine.cpp:207`) but does not run it by default, and Julia does not set `-enable-machine-outliner` |

The JIT path of Julia gives the entry the same standing:

- Codegen makes the entries of a code instance with external linkage
  (`codegen.cpp:8862`, 9128). The JIT gives each one an exported, callable
  symbol (`jitlayers.cpp:1119-1138`).
- A module of the JIT holds a batch of code instances (`jitlayers.cpp:569-592`).
  A call inside the batch goes to the function in the module. A call to a code
  instance of another module goes to the absolute address of its entry
  (`linkCISymbol`, lines 2751-2785), or to a trampoline through `jl_invoke` (lines
  2704-2716). A jump at the old entry reaches the first, and the change of Julia
  covers the second.
- No code of the JIT gives an entry local linkage before the passes. Only on
  Windows does a private function become internal (`decorate_module`, lines
  2885-2902).

So in the tree, no pass and no option changes the calling convention or the type
of an entry. Two kinds of input can change that: an option in
`JULIA_LLVM_ARGS` (`-force-attribute`, `-enable-ipra`), and `gcstack_arg = 0` in
the parameters of codegen, which gives an entry the C convention. The C
convention alone is not enough for a change, because the address of an entry is
taken in an image and the entry is external in the JIT.

### The runtime

| The place | What kept code reaches | The class |
| --- | --- | --- |
| A direct call; the slot of a thunk, which the load fills one time (`staticdata.c:2913-2933`); the pointers of an opaque closure (`opaque_closure.c:132-137`) | the old entry | run time: the jump |
| `jl_invoke` with a method instance, `gf.c:4368` | the code that the lookup by world finds | run time: the lookup; **door D3** for a changed method |
| Dispatch, `jl_apply_generic` | the method that dispatch finds now | run time: the lookup |
| `jl_get_abi_converter` for `@cfunction`, `runtime_ccall.c:395` | the code of a new lookup, when the world changed | run time: the lookup |
| The generator of `@generated`, `method.c:805` | it runs in the world of the definition of its method | as stock; see D4 |

### The places that are not sure

- **N1. A recursion group.** A member reads the facts of another member before
  the group is complete (`typeinfer.jl:1413`). At the end, each member gets the
  merged effects of the group (`finish_cycle`, `typeinfer.jl:433-448`). The
  audit did not show that each fact that a member used is in the stored summary
  of the other member.
- **N2. An edge that names a method instance, when the callee also has a code
  instance from another run.** The facts of the caller come from the frame, and
  the test compares the code instance.
- **N3. The form of the call.** The audit found that the holder compared one
  flag only. A probe then found a case: a new method with a type parameter for
  an old signature gives another form (`trace/call_form_probe.jl`). The stop
  now compares the whole form (section "The checks of N3 and N5, and the read of
  N4").
- **N4. `GlobalOptPass` and the back end.** Read and probed: no pass and no
  option of the tree changes the entry of a code instance (section "The read of
  N4"). Two inputs that the stop does not compare can change that: an option in
  `JULIA_LLVM_ARGS`, and `gcstack_arg = 0`.
- **N5. The equality of two refined results.** The test compares them as
  lattice elements, and the stop now also compares them as objects.
- **N6. A jump that fails, and new code of the file.** The link can bind new
  code of the file to the old entry of a member that has no jump, and the rule
  of D5 does not reach that code. Found by the read of the unread places. Its
  rule is in the stop (section "The rules of D6, D7 and N6"). The count of
  failed jumps is 0 in each run with the jumps.

### A difference from stock in an old world

Code that runs in an old world reaches the new code through the jump. Stock
runs the old code there. Four kinds of code run in an old world: the generator
of `@generated`, a task from before the change, an opaque closure from before
the change, and a call with `invoke_in_world`. This is not about the kept code.
But with the stop, such code gets the new body when the callee has a jump, and
the old body when it has none.

### The rules that close the doors

These rules are proposed by the assistant. These rules are in `stop.jl`: D1 over
the stored type, D2, N1 and N2 in `add_by_rules!`, D4 in `compute_stop` (section
"The rules of D6, D7 and N6"), and D5 in `write_jumps!`.
`holder-tree/check_rules.jl` checks them on a small case. D3 is closed by a
change of Julia (section "The change of Julia"). The other forms of D1 and D3
are not in the code.

| | The rule | What it needs |
| --- | --- | --- |
| D1 | The caller gets only the type of the exception of a frame of the same run. Or the compiler writes a value entry when that result is not a type | a change of the compiler, and a new build of each package file |
| D1, over the stored type | A kept caller of a member of the list goes into the list when old code of the member stores an exception type that is not `Any` | the stored code instances |
| D2 | A caller that names a method instance of a changed method with no code instance from before the change goes into the list | the stored edges |
| D3 | A member of a changed method with a kept caller needs old machine code with a jump, or an old constant result. If not, its kept callers end again | the stored code instances |
| D3, with the list | For such a member with no old machine code and no old constant result, each kept method instance that names it goes into the list | the stored edges and code instances |
| D3, with a forward | Each valid old code instance of such a member gets the machine code of the new code for the same types | new machine code of the member at the load, and a write of three fields of the code instance |
| D4 | A method instance of the cone whose method has a generator goes into the list when its trace has no entry of its own body, or when the generator gives another body after the change (section "The rules of D6, D7 and N6") | the trace, and a change of the compiler |
| D5 | When the holder writes no jump for a member with old machine code, its kept callers end again. The holder writes a jump at each old entry of a member | the stored code instances |
| N1 | Each member of a recursion group that holds a member of the list goes into the list | the stored edges of the cone |
| N2 | A caller whose edge names a member of the list as a method instance goes into the list | the stored edges |

For D1, no rule over the stored data is exact: the code instance does not store
what the caller got. The first form makes a caller of the same run equal to a
caller that reads the cache, which gets only the type today. The form over the
stored type is safe and not exact. Inference holds more than the type of an
exception only as a constant or as a struct with a known field, and the
compiler never stores the type `Any` for such a result (`widenconst`,
`typelattice.jl:734-744`). So a caller of a member that stores `Any` got only
the type. The form also takes a caller that got only the type of a member that
stores another type.

The second form of D3 puts the callers into the list before the inference, in
place of an end after the test. The child then compiles them again, and the
test of their summary decides for their callers. The first form ends each
caller of each caller.

### The count of what each rule takes away

One run of the tree of holders counted the rules: `rule-4`, with the platform
sample and the option `--count-rules` of the study at that time. The count
changed no list and no code: the counts of the
cone, of the list, of the kept code and of the jumps are equal to those of the
run `stop-s6b`, and each test part passes. A
number below is a count of method instances that the stop keeps in one holder
after its load, and that the rule does not keep. No test of a summary failed
in the run, so the first row is also the kept code after the test.

| | B1 | B2 | W1 | W2 |
| --- | --- | --- | --- | --- |
| The stop keeps | 7,010 | 18,525 | 8,343 | 48,915 |
| D1, each kept caller of a member that can throw | 7,006 | 18,480 | 8,343 | 41,047 |
| D1, over the stored type | 0 | 0 | 0 | 0 |
| D2 | 0 | 0 | 0 | 0 |
| D3, the callers end again | 6,994 | 3,909 | 254 | 48,050 |
| D3, with the list | 14 | 669 | 51 | 6,787 |
| D4 | 0 | 0 | 0 | 0 |
| D5, the callers of a member with no jump | 0 | 0 | 0 | 0 |
| N1 | 0 | 0 | 0 | 15 |
| N2 | 0 | 0 | 0 | 6 |
| The rules together, with D1 over the stored type and D3 with the list | 14 | 669 | 51 | 6,878 |
| Their part of the kept method instances | 0.2 % | 3.6 % | 0.6 % | 14.1 % |

The row of the rules together is not a sum. A method instance that one rule
puts into the list is a member of the list for the other rules
(`add_lost_to_rules!`).

**Each rule but D3 takes away 21 method instances or fewer.** The rules for D2
and D4 take away none. The rule for D5 writes more jumps and takes away none.
The rules for N1 and N2 take away 15 and 6 method instances of W2.

**D1 has a rule over the stored data that takes away nothing in this sample.**
4, 2,262, 71 and 556 members of the list have a kept caller and can throw.
Each of them stores the exception type `Any`. So no kept caller got the value
of an exception, and the rule over the stored type finds no caller. This rule
needs no change of the compiler. The wide rule, each kept caller of a member
that can throw, takes away 84 to 100 % of the kept method instances.

**D3 is the rule that costs.** 6, 142, 37 and 457 method instances of a changed
method have a kept caller. 1, 2, 0 and 65 of them have old machine code, and 2
of B1 have an old constant result. The other 3, 140, 37 and 392 have none: the
rule is for them. The cone is each caller of a caller of a changed method, so
the first form takes away almost the whole cone when one such member is low in
the cone: 3.0 to 99.8 % of the kept method instances. The form with the list
takes away the 14, 669, 51 and 5,031 kept method instances that name such a
member, and the holders of a copy of one of them: 0.2 to 13.9 %.

**The stored data do not tell a direct call from a name.** A kept method
instance names such a member in its edges, because inference read the summary
of the member. Its code can call the member through dispatch, which finds the
new method. Only a direct call (an `:invoke` statement) holds the old method
instance. The stored source shows the kind of the call, but few code
instances keep their source: 0, 0, 0 and 898 of the callers have one.
Of the 898 callers of W2 with source, 1 holds a direct call of such a member.
A rule that reads the source must take each caller with no source, so it takes
away 6,693 method instances of W2 in place of 6,787. Of the callers, 1, 592,
47 and 975 have machine code.

**D5.** No holder has a member with old machine code and no jump. 9 members of
B2 and 20 of W2 have more than one old entry: 17 and 57 more entries. A jump at
each old entry writes these jumps.

**N1 and N2.** The cone holds 5, 43, 2 and 68 recursion groups with 32, 241, 27
and 325 method instances. The largest group has 15. 0, 1, 0 and 3 groups hold a
member of the list. The edges of the cone name 171, 410, 153 and 865 callees
as a method instance.

**D2 and D4.** No method instance of the cone names an instance of a changed
method that has no code instance. The cone of W2 holds one generated function,
with the standard generator.

**What the count does not show.** It is no measure of time. A method instance
that a rule takes away is one more for the compiler child: 6,878 for W2,
where the list has 922 members now. It is one sample with three changes. And a
door that the count finds closed here can be open for other code: the rule for
D1 takes away nothing only because each member stores `Any`. The count itself
takes 10 to 249 ms in a holder.

### The forward: the old code instance gets the new machine code

The rules over the stored data for D3 take away kept code. A forward takes
away none. It is proposed by the assistant, a probe shows it in one process,
and it is not in the stop.

The jump is for old machine code: a caller that holds the address of the old
entry gets the new code. A member of a changed method with no old machine code
has no entry for a jump. But its old code instance is valid, and it has no
machine code. The forward writes into that code instance the machine code of
the new code for the same types: the entry (`specptr`), the two flags for the
form of the call, and the pointer of the call (`invoke`). The compiler and the
runtime then find machine code at the old code instance, and they do not
compile the old body:

- The compile of a kept caller does not compile a callee that has machine code
  (`add_codeinsts_to_jit!`, `typeinfer.jl:2258`), and the link binds the call
  to the entry of that code instance.
- `jl_invoke` runs the valid code instance of the method instance that has a
  pointer of the call (`_jl_invoke`, `gf.c:5314`; `jl_method_compiled_callptr`,
  `gf.c:4368`).

The mode `forward` of the probe `trace/old_instance_probe.jl` is the mode
`keep` with the forward (`forward!`). It writes the three fields from Julia,
with no change of Julia.

| | With the keep | With the keep and the forward |
| --- | --- | --- |
| The caller of the case `later` | 2, the old body | 200, the new body |
| A call of the runtime with the old method instance of the case `later` | 1, the old body | 100, the new body |
| A call of the runtime with the old method instance of the case `dispatch` for the types of inference | 1, the old body | 100, the new body |
| A call of the runtime with an old method instance that has old machine code (three method instances) | 1, the old body | 1, the old body |
| The callers of the cases `ran` and `compiled` | 2, the old body | 2, the old body |

The forward does not change the last two rows: the old code instance has
machine code, and the jump of the holder is for it. The probe writes no jump.
After its call, the caller of the case `later` has one code instance: the kept
code ran, and it reached the new body.

What the probe does not show:

- The forward in the tree of holders. There, the old code instance is an
  object of an image, the holder is a fork, and a later file of changes can
  name the old code instance.
- A later change that ends the old code instance. The old method instance then
  has no valid code, and the runtime infers the old method again. The forward
  must then go into the code instance that the stop makes valid again, or into
  new code of the old method instance.
- That each such member has new machine code at the load. A compiler child
  marks each member with a kept caller for its compile
  (`list_members_to_compile`), but the holder counts new machine code only for
  a member with old machine code.
- An old code instance that keeps its source. The callees of the probe keep
  none.
- Code that runs in an old world. It gets the new body through the forward, as
  it does through the jump.

The forward went into the holder in one run, `door-4`, and the work stopped
there. 2 / 2 / 37 / 248 members of B1 / B2 / W1 / W2 had new code with no
pointer of the call at the load, so the forward had nothing to copy. Each one
was an instance of an old method, and nearly each one had a signature that is
not concrete. The way back for them ended 91 % of the kept code in B1 and 98 %
in W2. The change of Julia below replaces the forward.

### The change of Julia: a caller of the current world gets the current code

The rule is the choice of the owner. The runtime, the JIT and the compile ahead
of time compile only code that is valid in the world that they compile for. A
caller of the current world that asks for an instance of a replaced method, or
for ended code, gets the current code. A caller of an old world keeps the
behaviour of stock. The change is on the branch `current-code` of the fork
(`579d3af441`, local), made from `read-trace`.

```julia
@noinline callee(x::Int) = x          # the edit changes the body to x * 100
caller(x::Int) = callee(x) * 2        # kept, because the summary of callee is equal
caller(1)   # stock with the keep: 2, the old body; current-code: 200, the new body
```

| Place | What the change does |
| --- | --- |
| The insert of a method (`jl_method_table_insert`, `src/gf.c`) | It notes the replaced method and the method that replaces it in a table (`jl_replaced_methods`). The query `jl_method_in_place(m, world)` walks the chain and gives the newest method that is valid in the world. A method that keeps the bit `METHOD_SIG_LATEST_WHICH` needs no query. |
| The runtime (`jl_compile_method_very_internal` and `jl_invoke`, `src/gf.c`) | An instance of a method that is not in place in the world of the call gives way to the instance of the method in its place, for the same types. |
| The JIT step and the compile ahead of time (`add_codeinsts_to_jit!` and `compile!`, `Compiler/src/typeinfer.jl`) | They do not compile a callee whose code is ended in the world of the compile, or whose method is not in place. The call goes through the trampoline (`emit_tojlinvoke`) to `jl_invoke`, and the rule of the runtime holds there. |
| The list of requested instances (`Compiler/src/precompile.jl`) | It skips an instance of a method that is not in place. |

`jl_invoke` needs the rule too. The replacement ends the callers of the instances
of the replaced method, but not their own code: that code stays valid with an
open range of worlds. Stock code never names such an instance, because dispatch
finds the new method. Only kept code names it.

The tests of Julia pass on the new build: `worlds` (24 new checks; 5 of them
fail with the Julia of `read-trace`), `precompile`, and the tests of the
compiler. The stop does not use the forward. It keeps the rules of the list and
the jumps, because machine code that exists calls an old entry with no step of
Julia between.

**The probe.** The mode `julia` of `trace/old_instance_probe.jl` keeps the
caller and writes a jump at each old entry, with the Julia of `current-code`. In
each case but one, the kept caller returns 200, the new body, and a call of the
runtime with the old method instance returns 100. In the case `old world`, a
call in a world before the change returns the old bodies, as in stock. A call
through the rule costs more than a call of new code (the best of 5 runs of
1,000,000 calls):

| The case | The kept caller | A new caller |
| --- | --- | --- |
| An instance of a replaced method, a concrete signature | 114.3 ns | 1.7 ns |
| Ended code of a method that stays | 12.9 ns | 1.7 ns |
| An instance of a replaced method, a signature that is not concrete | 142.7 ns | 5.6 ns |

A call of an instance of a replaced method takes the compile path at each call:
the query, a type intersection, the lookup of the new instance, and a call with
boxed arguments. The change has no cache for it.

**The stop in the tree with the new Julia** (`current-3`, `current-4`,
`current-5a`, `current-5b`). Each test part passes. No part compiles an old
body, no load adds one, the stock check refuses no code, and no member fails the
test of the summaries. The stop keeps the same code as in `door-2`: 7,010 /
18,525 / 8,343 / 48,900 method instances in B1 / B2 / W1 / W2. Two counts move
between runs with either Julia: the code instances of the file of R (153,949 to
153,968), and the code instances of the cone of B2 and W2 (by 1). The kept
counts do not move. The check of the kept code
(`current-4`) finds no different summary, and the same 1 and 12 different
sources in B2 and W2 as `stop-s5a`, whose cause is in the stock compiler.

The measure (1 MB = 1,024 kB):

| | The stop with the forward (`door-4`) | The stop with the rules and the jumps (`door-2`) | The stop with the change of Julia, empty store and full store (`current-5a`, `current-5b`) |
| --- | --- | --- | --- |
| The edit to the last result, W0 / W1 / W2 | 2.3 / 19.4 / 102.4 s | 2.3 / 8.1 / 19.1 s | 2.2 / 8.2 / 18.3 s and 2.2 / 8.1 / 18.5 s |
| The three worktrees are ready | | 59.5 s, empty store | 58.5 and 13.5 s |
| The peak of the sum of Pss after the edit | 7,323 MB | 2,837 MB | 2,812 and 2,974 MB |
| The processor time after the edit | | 43 s | 40 and 41 s |

The change of Julia costs nothing that the measure shows. The parts of W2 take
5.8 s after the change, as in `door-2`, so the cost of a call through the rule
does not show in them.

### The checks of N3 and N5, and the read of N4

**The check of N3** (`find_form_difference` in `holder-tree/stop.jl`). It
compares four things of the old and the new code instance, in this order:

1. the flag of a specialized entry (`call_form_flag`);
2. the kind of the entry: none, constant, `args`, type parameters, interpreted
   or specialized (`call_form_entry`);
3. whether the method instance needs its type parameters at run time, by the
   rule of `uses_specsig` (`call_form_type_parameters`);
4. the types of the arguments: the signature of an `ABIOverride`, or the types
   of the method instance (`call_form_types`).

The test of the summaries fails a member with a difference
(`stop_failed_call_form_*`), and the step of the jumps writes no jump for it
(`jump_other_form`). The case in `holder-tree/check_rules.jl` is the case `h` of
the probe of N3. The old entry has the form `args`. The new instance needs a
type parameter, and the check refuses its code of inference
(`call_form_entry`).

**The check of N5** (`has_same_refined_result`). When the lattice compare
accepts two stored refined results, the stop also compares them as two trees
of objects. A `PartialStruct`, an `InterConditional`, an `InterMustAlias`, a
`PartialOpaque`, a `PartialTask` and a vector are nodes. Each other object is a
leaf, compared with `===`. A member that only the object compare refuses fails
with `stop_failed_refined_object`. The case in `check_rules.jl` shows that
`Const(nothing)` and `Nothing` are equal as lattice elements, and that the
object compare refuses them.

**The run** (`proof-3`, the run of `current-3` with the two checks). Each of the
46 test parts passes. No part and no load makes an old body, and the stock
check refuses no code.

| Holder | Tested members | Their stored refined results: constant / partial struct / condition / other | Members that a new check fails | Kept method instances |
| --- | --- | --- | --- | --- |
| B1 | 6 | 3 / 0 / 0 / 0 | 0 | 7,010 of 7,010 |
| B2 | 2,262 | 2,157 / 37 / 3 / 0 | 0 | 18,525 of 20,784 |
| W1 | 71 | 0 / 0 / 0 / 0 | 0 | 8,343 of 8,379 |
| W2 | 766 | 169 / 140 / 2 / 0 | 0 | 48,900 of 49,355 |

The kept counts are those of `current-5a`. The edit to the last result is 2.3 /
8.2 / 18.5 s for W0 / W1 / W2, the peak of the sum of Pss after the edit is
2,813 MB, and the processor time after the edit is 42 s.

**The read of N4** is the table of the section "The read of N4" above.

**The probe of N4** (`trace/pass_probe/`). The package `PassProbe` has three
callees with direct calls from one caller each: a specialized entry, an entry of
the form `args`, and the function of an atomic modify. The probe compiles it in
the JIT, and into a package file at `-O1` and `-O2`. LLVM prints each module
before and after each run of `GlobalOptPass`. The probe compares the calling
convention, the return type and the types of the parameters, with their
attributes, of each function definition.

| The way | Runs of `GlobalOptPass` | Definitions compared | Heads that changed | Entries that a run deleted | Runs that see a local entry / of them with a table of addresses |
| --- | --- | --- | --- | --- | --- |
| JIT | 16 | 44 | 0 | 0 | 0 / 0 |
| package file, `-O1` | 30 | 83 | 0 | 0 | 2 / 2 |
| package file, `-O2` | 30 | 83 | 0 | 0 | 2 / 2 |

The specialized entries have `swiftcc`. The wrappers and the entries of the
form `args` have the C convention, so for them only the linkage and the taken
address stop the pass. In the package file, the first run on the module of the
code sees `jl_fvars`, and the second run sees the table of its partition,
`jl_fvar_ptrs_0`.

The JIT keeps an object cache in the depot (`objcache.h:22-27`). When the cache
has the object of a module, the JIT runs no pass (`jitlayers.cpp:1171`). So the
probe sets `JULIA_OBJCACHE=0`.

### The read of the places that the audit did not read

The audit did not read six places:

1. the generator path of `JuliaLowering`;
2. `emit_specsig_to_specsig`, `gen_invoke_wrapper` and the wrapper of
   `@cfunction` in `codegen.cpp`;
3. the check of the code instances at the load of an image, and the
   interpreter;
4. the parts of an image, apart from the link of a call;
5. `EscapeAnalysis.jl`, and the tfuncs apart from `return_type`;
6. the function passes of LLVM, and the back end apart from the options that
   work across functions.

The read covers them in the tree `julia-current-code` at `579d3af441`, and in
LLVM 23.1.4 of the branch `julia-23.1.4-1` of `JuliaLang/llvm-project`. The line
numbers of this section are lines of those trees. Three surveys gave the
places. Each door, and each place that a result below rests on, was read again
after the surveys. The other lines of the table are from the surveys. The read
uses the classes of the audit and one more: **as stock**, a place that behaves
the same with the stop and with stock. The read changes no code of the stop.

**The read found two doors, and a probe shows each.** A generated body can keep
the expansion of a macro of an old world (D6). In an image, a pass of LLVM can
copy a callee of the function of an atomic modify into the caller, with no
trace entry (D7). One more case is not sure (N6).

| The place | What it reads, or what kept code reaches | The class |
| --- | --- | --- |
| The stub of `JuliaLowering`, `Base.SyntaxGeneratedFunctionStub`, `JuliaLowering/src/runtime.jl:237-304` | It runs the generator in the world of the definition, as the standard stub does. It expands the macros of the generated body in the world of the inference (lines 274, 281), and stores the bindings of the body as edges (lines 291-300) | as stock for D4; **door D6** for a macro |
| The standard stub, `Core.GeneratedFunctionStub`, `base/expr.jl:1845-1890`; `method.c:771-900` | the same; the lowering of flisp expands the macros in the last world | **door D6** for a macro |
| `emit_specsig_to_specsig` and `gen_invoke_wrapper`, `codegen.cpp:7895-8050`, 8858-8935 | the types of the two entries, the result type, the constant result (`emit_abi_constreturn`, line 8191) and the target entry | summary, and the entry |
| The wrapper of `@cfunction`, `emit_abi_call`, `codegen.cpp:8231-8270` | nothing at compile time; at each call it compares the world, and calls `jl_get_abi_converter` when the world changed (line 8267) | run time: the lookup |
| The check at the load, `reinfer.jl:236-242`, 377-409, 785-792; `staticdata_utils.c:957` | It never changes a code instance that was in memory before the load. An edge that names a replaced method is not valid. A callee gives its range to its caller | the claim of the stop: the check trusts each code instance that the stop made valid again |
| The interpreter, `interpreter.c:880-919`, 988 | It runs the lowered source with dispatch in the current world. A statement `:invoke` comes only in an opaque closure from optimized IR, in its own world. A callee whose entry is the interpreter is reached through `jl_invoke` | run time: the lookup; as stock for the opaque closure |
| The partitions of an image, `partitionModule`, `aotcompile.cpp:1843-1935` | A caller and each callee of a direct call go into one partition | see D7 |
| The slot of a thunk, `staticdata.c:2925-2931`; the equal code instance of the link, `aotcompile.cpp:1175-1177` | an old entry of a method instance | run time: the jump; **N6** when a jump fails |
| The data of a `@cfunction` in a file, `runtime_ccall.c:430-435` | the cached code instance, only while it is valid | run time: the lookup |
| The code parts of a store, `aotcompile.cpp:1141-1170` | nothing: the tree sets no provider | no read |
| The escape analysis, `ssair/EscapeAnalysis.jl:964-974`; `optimize.jl:721-738` | the escape facts of the callee, or with none, a flag of its effects | summary |
| The tfuncs | About 135 of 151 read only the types of the arguments. The others read a method table or a binding (stock edges), the summary, or take a body through the inline step with an entry (`abstract_modifyop!`, `abstract_finalizer`) | summary, trace, or stock edges |
| `try_inline_finalizer!`, `ssair/passes.jl:1647-1651` | the source of the finalizer, to choose not to inline it | choice |
| The function and loop passes, `pipeline.cpp:332-650`, and the back end of x86 | the type, the calling convention, the attributes, the linkage and the name of the callee. Julia sets the attributes from the types and the result type (`get_specsig_function`, `codegen.cpp:8934-9160`), with no `nounwind`, `willreturn` or `memory` | summary |
| The alias analyses, `pipeline.cpp:752-758`; `BasicAliasAnalysis.cpp:841-870` | the attributes of the call and of the callee | summary |
| The inline candidates of the loop unroll, `CodeMetrics.cpp:141-152`; the rule of `InstCombine` for two calling conventions, `InstCombineCalls.cpp:4947-4955` | a linkage and a count of uses; whether the callee has a body in the module. Julia gives the call and the function the same convention | choice |
| The library functions, `TargetLibraryInfo.cpp:954-988`; `AggressiveInstCombine.cpp:2095-2101` | an exact name of the standard list. The name of a code instance has a prefix such as `julia_` and a number, so it never matches | no read |
| `MultiVersioningPass`, `llvm-multiversioning.cpp:98-118`, 277-360 | the bodies of the functions of an image, to choose clones. This build has one image target (`Base.current_image_targets()`) | not examined for more than one target |
| `ExpandAtomicModifyPass`, `llvm-expand-atomic-modify.cpp:359-396` | the body of the helper, of the function of the modify, and of at most two levels of callees of the function, when the body is in the module | trace: copy for the function; **door D7** for its callees |

**D6. A macro in a generated body.** Each stub runs the generator in the world
of the definition, but the lowering of the generated body expands its macros in
a later world. The code instance stores only the bindings of the body as edges,
and no edge names a macro. Each inference runs the generator again. So stock
gets the new expansion when another edge ends the generated code. The stop
keeps the old expansion. The probe `trace/generator_macro_probe.jl` shows it,
with the output in `holder-tree/record/equal-summary/unread-generator`:

- The generated body of `made(x)` is `:(step(x) * @scale())`.
- The change gives the macro `@scale` the result 100 in place of 1. It gives
  the callee `step` a new body with an equal summary: `Int64`, the effects bits
  16608, no constant result.
- Stock ends `made` through `step`, infers it again, and runs the generator
  again: `made(1)` is 100. The keep of `stop.jl` gives 1.
- A change of the macro alone gives 1 also in stock.
- The stub of `JuliaLowering` and the standard stub
  (`JULIA_USE_FLISP_LOWERING=1`) give the same four results.

**D7. A copy of the pass of an atomic modify.** For each atomic modify, the pass
inlines the helper and the function of the modify. Then, for at most two more
levels, it reads and inlines the function that the last one calls with the old
value, if that body is in the module. An image gives no safepoint at the entry
to a code instance with an inlining cost below `UINT16_MAX`, so that the pass
can inline it (`aotcompile.cpp:1259-1260`). The JIT gives each code instance a
safepoint at its entry (`jitlayers.h:445`, `codegen.cpp:9726`), and its fence
and its call stop the match (`canReorderWithRMW`, lines 180-206). The probe
`trace/atomic_copy_probe/` shows the copy, with the output in
`holder-tree/record/equal-summary/unread-atomic-copy`:

- `change_through!` gives `apply_noinline` to `@atomic`, and `apply_noinline`
  calls `add_value` with a call-site `@noinline`.
- In the package file, the machine code of `change_through!` is `lock xadd`
  with no call: the add of `add_value`.
- The trace of `change_through!` names `apply_noinline` as a copy. The trace of
  `apply_noinline` is empty, and its inferred code holds `invoke add_value`.
- So after a change of `add_value` with an equal summary, the stop keeps the old
  add in `change_through!`. The jump at the old entry of `add_value` is not on
  its path. Stock ends `change_through!` through the back edges.

**N6. A jump that fails, and new code of the file.** When the holder writes no
jump for a member, the rule of D5 ends the kept callers again. But the link can
bind new code of the file to the old entry of that member: the slot of a thunk,
or an equal code instance. That code is not yet a caller, because the check
inserts its back edges after the stop. The count of failed jumps is 0 in each
run.

**The rules that the read proposed.** The read proposed these rules. The
section "The rules of D6, D7 and N6" gives the rules that are in the stop, with
their counts.

| | The rule | What it needs |
| --- | --- | --- |
| D6 | A method instance of the cone whose method is generated goes into the list, with either stub | the method |
| D7 | The inline step of an atomic modify also writes a copy entry for each callee that the function reaches through `:invoke` in at most two levels | a change of the compiler, and a new build of each package file |
| D7, over the stored edges | A kept caller goes into the list when a member is at most two levels of stored edges below a code instance that its trace names as a copy | the trace and the stored edges |
| N6 | When the holder writes no jump for a member with old machine code, each code instance of the loaded file whose edges name the member ends at the load | the stored edges of the file |

The rule of D6 makes the rule of D4 cover each generator. With it, the stop
gives the four results of stock in the probe. The first form of D7 takes a
little more than the pass copies, so it is safe. The second form takes more
callers than needed, because it also follows each copy of the inline step, and
the callees of such a copy stay calls. The assistant recommends the rule of D6
and the first form of D7. A third form of D7 changes Julia: an image gives a
safepoint at the entry to each code instance, as the JIT does. But then the
pass also stops at the function of the modify when the image compiles it as a
code instance of its own, so stock code gets slower.

The stop has more exact forms of two of these rules. The rule of D6 also
covers a frame with constant arguments, which runs the generator again, and it
puts a member into the list only when the generator gives another body. The
rule of D7 is where the compiler gives the sources of a compile to the code
generator, and not in the inline step: that place reads the sources that the
code generator reads.

**What the read did not read:**

- an image for more than one processor target, with the clones of
  `MultiVersioningPass`;
- the passes that a plugin of LLVM registers. The tree registers none.

### The rules of D6, D7 and N6

Two plans put a rule for D6, D7 and N6 into the stop:
`plan/done/the-stop-closes-each-door-that-the-read-found.md` and
`plan/done/the-stop-compares-the-body-that-a-generator-gives.md`. Two of the
rules need data that the compiler did not write. So each of them is a change of
the compiler on a local branch of Julia:

- `atomic-copies` (`54856e2c7e`), made from `current-code`: the trace of a
  caller names each callee that the pass of an atomic modify can copy.
- `generated-bodies` (`161b4589bd`), made from `atomic-copies`: the trace of a
  code instance holds each body that a generator gave to its inference.

With the three rules, each probe gives the result of stock, each test part
ends with `done`, the check of the kept code finds no new different source, and
each bar of the measure holds. The list and the kept code of the platform
sample are the same as before the rules.

**The rule of the generators (D4 and D6).** The compiler writes an entry
`GeneratedRead(instance, kind, value)` into the internal edge stream of a
frame, beside the entries `CalleeRead` of the trace:

- *Kind `READ_BODY`.* Each frame of a generated method writes one, where it gets
  its code (`retrieve_code_info_and_read`, `Compiler/src/utilities.jl`). The
  value is a copy of what `get_staged` gave, or `nothing` when the generator
  can not run.
- *Kind `READ_LIMIT_METHOD`.* `method_for_inference_heuristics` runs the
  generator of a callee in the frame of the caller, and reads one field of the
  body: the method for the limit of a recursion. The entry goes into the stream
  of the caller, with that method or `nothing`. This runs only for a generator
  that is not a `Core.GeneratedFunctionStub`.
- `ReadTrace` has a third field, `generated`. `compute_read_trace` collects the
  entries, also through each local proof of a frame with constant arguments.
  `materialize_inference_edges` leaves them out of the edges.

The stop reads these entries for each code instance of a member of the cone
that is not in the list yet (`find_generator_reason` in `stop.jl`):

- A member whose method has a generator, and whose trace has no `READ_BODY`
  entry for its own method instance, goes into the list (`stop_generator`).
  This is the rule of D4.
- For each entry, the stop calls `Base.Compiler.get_staged(instance, world)`
  with the world after the change, once for each method instance in one stop
  (`GeneratorRuns`). When the result is not the same as the value of the entry,
  the member goes into the list (`stop_generator_body`,
  `stop_generator_limit`).

The rule is exact: the stop calls the function that a new inference calls, for
the same method instance, in the same world. Stock infers a member again when
an edge ended its code, and each frame of a generated method then calls
`get_staged` in the new world. Stock does not end the code of a generated
method when only a macro of its body changes, and the stop keeps that code too.

The compare (`is_same_body`, `is_same_statement`) gives "not the same" for a
doubt:

- Two `CodeInfo` objects are the same when each field is the same. A vector is
  the same when each element is the same. An `Expr` is the same when its head
  and each argument are the same.
- Each other value is the same only when it is `===`. So a different array with
  equal elements is not the same. The expression under `:copyast` compares part
  by part, because the runtime copies it at each run.
- `nothing` is the same only as `nothing`.
- The compare leaves out the field `has_image_globalref`. It holds whether the
  module of a global of a statement is in an image in the process of the run
  (`jl_resolve_definition_effects_in_ir`, `src/method.c:592-596`). So a body of
  a generator of a package, in the package file of that package, has `false`,
  and each later run has `true`. The compare compares the statements by `===`,
  so the field can differ only by the state of the modules in the process. Its
  one reader is `scan_new_method!` (`Compiler/src/bindinginvalidations.jl:178`),
  which reads the stored source of a method and not a body that inference took.

**The rule of D7.** `trace_atomic_modify_copies!`
(`Compiler/src/typeinfer.jl`) runs at the end of the compile ahead of time and
in `add_codeinsts_to_jit!` before the call of the code generator:

- For each code instance of the list whose source has a statement
  `:invoke_modify`, the trace gets a copy entry for each callee of level 1 and
  of level 2 (`add_copy_reads!`).
- Level 1 is each callee that a statement `:invoke` names in the source of the
  function of the modify. Level 2 is the same for the source of each callee of
  level 1. The depth is the depth of the pass, `ATOMIC_MODIFY_COPY_LEVELS = 2`.
- The rule reads a source where the code generator reads it: the list of the
  compile, or the stored source of the code instance. A callee with no source
  there has no body in the module, so the walk does not go below it.
- The rule runs after the whole compile. When a callee has no stored source,
  the compile infers it again later, so the sources are complete only at the
  end.
- `stop.jl` needs no change: the rule of the copy reads the new entries.

The pass can not report what it copied: `jl_create_system_image` writes the data
of an image before the passes run (`src/precompile.c:142`, 173).

**The rule of N6.** After `write_jumps!` in a holder, `end_file_code!` ends each
code instance of the loaded file whose edges name a member with an old entry
that takes no jump. Its last world is the world before the load, so no call
runs it. A member whose new code ended in this way is a member with no jump
too, and its kept callers end again. The rule repeats until it adds no member.
`write_jumps!` puts each case with no jump into the way back: an entry that is
not aligned, a write that fails, no new machine code, another form of the
entry, and a refused jump. The counts are `stop_file_code_ended` and
`stop_no_jump_again`. The option `--refuse-jumps` of the tree makes each jump
fail, for a run of the way back.

**The probes.** Each probe applies the functions of `stop.jl` to the code of a
package file, in the order of a holder (`trace/stop_in_process.jl`). The stop
keeps only code of an image, so a probe with the code of a script shows
nothing.

| The probe and the case | Stock after the change | The stop with the rules |
| --- | --- | --- |
| `generator_stop_probe`, the macro changes | `made(1) = 100`, `call_constant(2) = 102`, `made_weighted(1) = 1` | the same: `made` and `call_constant` are in the list by the bodies of `made` and `made_apart`, and `made_weighted` is kept |
| `generator_stop_probe`, only the callee changes | `made(1) = 1`, `call_constant(2) = 3`, `made_weighted(1) = 1` | the same: the three are kept |
| `generator_stop_probe`, a function that the generator calls changes | `made(1) = 1`, `call_constant(2) = 3`, `made_weighted(1) = 1` | the same: the three are kept |
| `atomic_copy_probe`, `add_value` and `level_2` change | `change_direct!`, `change_through!` and `change_chain!` each give `1 => 103` | the same: each is in the list by the rule of the copy |

- Each case of `generator_stop_probe` runs with the two stubs, and gives the
  same results with each. Before the rules, the stop gave `made(1) = 1` and
  `call_constant(2) = 3` in the first case.
- `call_constant` calls the generated function with a constant argument. Its
  trace holds the body of `made_apart` from the frame with that argument, and
  `made_apart` is not in the cone.
- In the third case, stock gives `made_weighted(1) = 1`: the generator runs in
  the world of the definition, so a change of a function that it calls does not
  reach the body.
- In `atomic_copy_probe`, the machine code of `change_chain!` has one call, of
  `level_3`, and one `lock cmpxchg`. So the pass copied `apply_chain`, `level_1`
  and `level_2`, and the trace names these three and not `level_3`. Before the
  rules, the stop gave `1 => 3` for `change_through!` and `change_chain!`.

**The counts in the tree.** The run of the platform sample with an empty store,
before the rules, with the first form of the rule of D6, and with the exact
rule:

| The count, B1 / B2 / W1 / W2 | before the rules (`current-5a`) | the first form (`close-8a`) | the exact rule (`exact-5`) |
| --- | --- | --- | --- |
| The cone | 7,010 / 20,784 / 8,379 / 49,355 | 7,010 / 20,779 / 8,357 / 49,316 | 7,010 / 20,784 / 8,379 / 49,355 |
| The list | 6 / 2,776 / 102 / 937 | 29 / 2,845 / 104 / 1,050 | 6 / 2,776 / 102 / 937 |
| The kept code | 7,010 / 18,525 / 8,343 / 48,900 | 6,987 / 18,451 / 8,319 / 48,748 | 7,010 / 18,525 / 8,343 / 48,900 |
| `stop_copy` | 0 / 2,205 / 36 / 273 | 0 / 2,224 / 36 / 321 | 0 / 2,205 / 36 / 273 |
| The jumps | 1 / 419 / 31 / 264 | 18 / 449 / 33 / 302 | 1 / 419 / 31 / 264 |
| The runs of a generator | | | 5 / 4 / 1 / 8 |
| Their time | | | 15.3 / 1.0 / 0.03 / 1.3 ms |

- The first form had two parts. Part a put each generated method instance of
  the cone into the list. Part b put each member whose trace names an instance
  of a generated method as a copy into the list: 23 / 50 / 2 / 64 members, and
  their holders of a copy followed them. The generators were `Base.structdiff`,
  `ntuple` with a `Val`, and `merge` of two named tuples.
- With the exact rule, `stop_generator`, `stop_generator_body` and
  `stop_generator_limit` are 0 in each holder: after each change of the sample,
  each generator gives the body that the trace holds. The counts of the
  compiler child and of the holder are the same in each holder.
- The first stop of a process compiles the generators that it runs: B1 needs
  15.3 ms for 5 runs, and a later stop 0.03 to 1.3 ms.

**The way back when each jump fails** (`close-6`, with `--refuse-jumps` and the
first form of the rule of D6). Each of the 45 test parts ends with `done`, the
stock check refuses no code, no part compiles an old body, and no load adds
one:

| The count | B1 | B2 | W1 | W2 |
| --- | --- | --- | --- | --- |
| Old entries with no jump (`jump_refused`) | 18 | 448 | 32 | 234 |
| Kept members that end again (`jump_ended_again`) | 136 | 3,963 | 4 | 31,215 |
| Code instances of the file that end (`stop_file_code_ended`) | 0 | 21 | 2 | 3 |
| Members that join the set in a later round (`stop_no_jump_again`) | 0 | 0 | 0 | 0 |

The last result comes 2.3 / 11.8 / 98.0 s after the edit in W0 / W1 / W2. The
way back of B2 ends 3,963 kept members, and W2 is a copy of B2, so the parts of
W2 compile that code when they run. Each old entry is in the set from the
start, so the repeat of the rule of N6 does not run here. `check_rules.jl`
checks the repeat on data that it makes.

**The check of the kept code** (`exact-6`, with `--check-stop`). No kept method
instance has a different summary. The kept method instances with a different
source are 0 / 1 / 0 / 6 in B1 / B2 / W1 / W2. Each of them is among those of
`current-4` (1 in B2, 12 in W2). The other 6 of W2 in `current-4` are
`_is_no_edit` and five instances of `is_undo_step`: their kept source called
`Base._all`, and their new source `Base.var"#all#833"`. With the new Julia,
their two sources are the same. The cause was not examined.

**The measure.** Each run is the platform sample, with an empty store (`a`) and
with the full store of that run (`b`). The numbers are those of the records
(1 MB = 1,024 kB):

| The measure | The stock way | before the rules (`current-5a`, `current-5b`) | the first form (`close-8a`, `close-8b`) | the exact rule (`exact-7a`, `exact-7b`) |
| --- | --- | --- | --- | --- |
| The edit to the last result, W0 / W1 / W2, empty store | 56.4 / 26.1 / 113.9 s | 2.2 / 8.2 / 18.3 s | 2.3 / 10.9 / 19.2 s | 2.3 / 8.3 / 18.9 s |
| The same, full store | | 2.2 / 8.1 / 18.5 s | 2.3 / 10.7 / 19.0 s | 2.3 / 8.2 / 18.8 s |
| The three worktrees are ready, empty store and full store | 284.6 s | 58.5 and 13.5 s | 63.3 and 13.8 s | 59.9 and 13.8 s |
| The peak of the sum of Pss after the edit | 12,033 MB | 2,812 and 2,974 MB | 3,133 and 3,145 MB | 2,805 and 2,957 MB |
| The processor time after the edit | 301 s | 40 and 41 s | 49 and 47 s | 43 and 42 s |
| The compiler child of W1 | | 2.1 and 2.1 s | 4.7 and 4.6 s | 2.1 and 2.2 s |

- Each measure of the exact rule is better than the stock way.
- The last result of W0 / W1 / W2 comes 5 / 1 / 3 % later than before the
  rules with an empty store, and 5 / 1 / 2 % later with the full store.
- With the first form, the last result of W1 came 33 % and 32 % later. Part b
  put the test function `test_roster_table()` into the list of W1, because it
  holds a copy of `Base.structdiff`. Its machine code has 384,126 of the
  544,532 bytes of the file of W1. The exact rule keeps it.

**Facts found in this work:**

- **When no frame is made, no entry is written.** This is the case when the
  generator gives no body and the method has no source. The caller then holds
  no part of a body, and it takes the summary of an unknown call.
- **The system image holds 1,442 bodies in 262 traces, in 408 pairs of a trace
  and an instance.** A code instance with many frames with constant arguments
  of one generated method holds many equal bodies. The bodies have 345,267
  statements. The system image of `generated-bodies` has 185,932,704 bytes,
  4.4 % more than that of `atomic-copies`.
- **A field of a frame on the stack is also a read of a body.** The walk of the
  frames above a call compares the limit method of the callee with the field of
  the body of a frame on the stack. That frame has its own entry. A new
  inference runs with another stack, so stock does not keep this read either.
  The read changes only how far inference widens a call.
- **6 calls of the records of the parts do not resolve with the Julia of
  `generated-bodies`:** 10 in place of 4. Each is a call of a closure of the
  compiler, such as `Base.Compiler.var"#93#94"`. The change adds one closure to
  `collect_callee_reads!`, so the later closures of the compiler get other
  numbers. A part compiles such a closure when it calls it.
- **A new system image compiles the package files of the depot again.** The
  first run with each new Julia has the three worktrees ready after 99.7 s
  (`close-5`) and 99.0 s (`exact-5`), against 58.5 s in `current-5a`.

**Open after the rules:**

- **After a way back, the rule of the reached parts can select one part less.**
  The rule counts a call whose code the change ended, and it does not count a
  call that had no valid code before the change. In `close-6`, the way back of
  B2 ended the code of one call of the part `test_view_families` before the
  change of W2, so W2 ran 9 parts after its edit in place of 10. No run with
  the jumps had an entry with no jump, so this case did not occur in a normal
  run.
- **The trace keeps each equal body.** A step that keeps one body for equal
  bodies needs the compare in the compiler.
- **The branches `atomic-copies` and `generated-bodies` are local.**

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
- The passes that a plugin of LLVM registers. The tree registers none.
- The memory that the old code instances keep.
- The equality of two values of `analysis_results`.

## What is open after the three probes

The count, the jump and the stop in the tree are done. The stop used the record
of way 2a.

1. The proof that the kept code is correct. The check of the third probe is
   not exact with the stock compiler. Each door of the audit has a rule now:
   four in the stop, and D3 in Julia. N1 and N2 have a rule, N3 and N5 have a
   check in the stop, and N4 has a read and a probe. Two inputs that the stop
   does not compare can change an entry: an option in `JULIA_LLVM_ARGS`, and
   `gcstack_arg = 0`. The read of the places that the audit did not read found
   two doors, D6 and D7, and one case that is not sure, N6. Their rules are in
   the stop and in the compiler (section "The rules of D6, D7 and N6").
2. The changes of Julia are local, on the branches `current-code`,
   `atomic-copies` and `generated-bodies`. The rule of `current-code` has no
   cache for a call through the rule.
3. The exit of a compiler child makes the code of the tests at level 0 now
   (the local branch `image-levels` of Julia, and the option `--test-level 0` of
   the tree): the last result of the large change comes 14.6 to 15.1 s after
   the edit ([holder-tree](../holder-tree/README.md), "The exit of a compiler
   child"). A split of one large function for LLVM, and the level 0 for the
   code of the product, are open.
4. The sum of Pss at rest, which is 29 to 205 MB higher with the stop.
5. After a way back, the rule of the reached parts can select one part less
   (section "The rules of D6, D7 and N6").

## The sources

Three surveys of `julia-fork-threads`, two runs of the platform sample
(`named-1`, `cone-1`), one run of the probe of the jump (`jump-2`), and the
runs of the third probe (`stop-s1a` to `stop-s6b` in
`holder-tree/record/equal-summary`). The lines of `gf.c`, `stmtinfo.jl`,
`inlining.jl`, `jitlayers.cpp`, `aotcompile.cpp`, `staticdata.c`, `codegen.cpp`
and `julia.h` that this document names were read again after the surveys. The
lines of `reinfer.jl`, `abstractinterpretation.jl`, `optimize.jl`,
`typeinfer.jl`, `pipeline.cpp` and `staticdata_utils.c` were checked by the
name of the function only.

The audit read `julia-read-trace` at `7affc5401f`: three surveys (the code
generator, the passes of LLVM, the runtime), a read of `Compiler/src` and of
`holder-tree/stop.jl`, and one run of the probe `trace/exct_probe.jl`
(`audit-exct` in `holder-tree/record/equal-summary`), and one of the probe
`trace/old_instance_probe.jl` (`audit-old-instance`). The count of the rules
is the run `rule-4` in that folder: the facts of each holder are in the rows
`loaded` of `events.tsv`, with the keys `rule_*`, and the first members that
the rule for D3 finds are in `stop-holder-*.tsv`.

The rules and the change of Julia: the runs `door-1a` to `door-4` (the rules
and the forward, with `read-trace`) and `current-3` to `current-5b` (the stop
with `current-code`) in `holder-tree/record/equal-summary`, and the mode `julia`
of the probe `trace/old_instance_probe.jl`. The change is the commit
`579d3af441` of the branch `current-code`: `src/gf.c`, `src/gc-stock.c`,
`src/julia_internal.h`, `Compiler/src/typeinfer.jl`,
`Compiler/src/precompile.jl` and `test/worlds.jl`.

The checks of N3 and N5 and the read of N4: the run `proof-3`, and the outputs
of the probes `trace/call_form_probe.jl` (`call-form`) and `trace/pass_probe/`
(`pass-probe`), in `holder-tree/record/equal-summary`. The read covers eleven
files of the branch `julia-23.1.4-1` of `JuliaLang/llvm-project`: the six
module passes, `TargetPassConfig.cpp`, `TargetOptions.h`,
`X86TargetMachine.cpp`, `X86TargetMachine.h` and `X86ISelLowering.cpp`. It also
covers `jitlayers.cpp`, `codegen.cpp`, `aotcompile.cpp`, `pipeline.cpp` and
`init.c` of `current-code`.

The read of the places that the audit did not read: three surveys of
`julia-current-code` at `579d3af441` and of LLVM 23.1.4, and the outputs of the
probes `trace/generator_macro_probe.jl` (`unread-generator`) and
`trace/atomic_copy_probe/` (`unread-atomic-copy`) in
`holder-tree/record/equal-summary`. The Julia of the probes reports
`7affc5401f*`, because it was built from the work tree that became
`579d3af441`. The read covers `JuliaLowering/src/runtime.jl`, `base/expr.jl`,
`src/method.c`, `src/interpreter.c`, `src/gf.c`, `src/staticdata.c`,
`src/aotcompile.cpp`, `src/codegen.cpp`, `src/jitlayers.cpp`,
`src/pipeline.cpp`, `src/llvm-expand-atomic-modify.cpp`,
`src/llvm-codegen-shared.h`, `Compiler/src/reinfer.jl`,
`Compiler/src/ssair/EscapeAnalysis.jl` and `Compiler/src/optimize.jl`. Of LLVM,
it covers `InstCombineCalls.cpp`, `CodeMetrics.cpp`, `TargetLibraryInfo.cpp`,
`BasicAliasAnalysis.cpp`, `AggressiveInstCombine.cpp` and the registration of
the passes of x86.

The rules of D6, D7 and N6: the runs `close-1-generator` to `close-8b` and
`exact-1-generator` to `exact-7b` in `holder-tree/record/equal-summary`, and the
probes `trace/generator_stop_probe/`, `trace/atomic_copy_probe/` and
`trace/stop_in_process.jl`. The change of `atomic-copies` (`54856e2c7e`) is in
`Compiler/src/typeinfer.jl` and `Compiler/src/stmtinfo.jl`, with tests in
`Compiler/test/inference.jl` and `test/precompile.jl`. The change of
`generated-bodies` (`161b4589bd`) is in `Compiler/src/types.jl`,
`Compiler/src/stmtinfo.jl`, `Compiler/src/utilities.jl`,
`Compiler/src/inferencestate.jl` and `Compiler/src/abstractinterpretation.jl`,
with tests in the same two files. The Julia of each branch reports the commit
of the branch before it with a `*`, because it was built from the work tree
before the commit.

- The replace of a method and the walk: `src/gf.c`.
- What a caller holds of a callee: `Compiler/src/stmtinfo.jl`,
  `Compiler/src/ssair/inlining.jl`, `Compiler/src/abstractinterpretation.jl`,
  `Compiler/src/typeinfer.jl`, `Compiler/src/optimize.jl`,
  `Compiler/src/reinfer.jl`.
- How machine code reaches a callee: `src/codegen.cpp`, `src/jitlayers.cpp`,
  `src/aotcompile.cpp`, `src/staticdata.c`, `src/pipeline.cpp`.
