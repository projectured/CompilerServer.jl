# The stop closes each door that the audit found

> **Status (2026-12-13): done; T4 stopped by section 6, and T5 to T7 were done in another
> plan.** T1 to T3 are done. T4 meets two conditions of section 6 (see T4). The owner chose a
> change of Julia as the way on (see T4). The plan
> `plan/done/a-caller-of-the-current-world-gets-the-current-code.md` made that change, removed the
> forward of T4 from the stop, and did T5 to T7 as its steps J4 to J6. The owner said "yes,
> implement the plan".
> The owner said "yes" to the question "Do I write that plan, with no change of code before you
> approve it?". Before that, the owner said "yes" to three questions: "Do I count what each rule
> costs, with one run of the tree of holders that adds counts to the rule of the probe and changes
> nothing else?", "Do I make a small probe that shows the door D3 in a run, with no change of the
> stop?", and "Do I add a mode `forward` to the small probe, which points the old version of the
> callee to the new code, with no change of the stop?". The decisions of section 3 are proposals
> of the assistant.

## 1. The frame

- **The goal** is the goal of the session: a more efficient use of the resources and a shorter
  development cycle. The three measures are the time from an edit to the result of a test part,
  the memory that one more agent costs, and the machine time of the tests and of the waits. The
  tree must beat the stock way in each measure.
- **The problem.** The stop of a change at an equal summary keeps most code of the cone, so the
  last result of the large change comes 18.1 to 18.2 s after the edit, against 35.4 to 35.5 s.
  That gain counts only when the kept code is correct. The owner said: "correctness is important
  so we should return to this question". An audit of each place that reads a callee found five
  places where kept code can differ from new code. It names them doors, D1 to D5. It also found
  places that are not sure, and two of them have a rule, N1 and N2. No rule is in the stop.
- **The largest door**, D3, in a small example:

  ```julia
  @noinline callee(x::Int) = x          # the edit changes the body to x * 100
  caller(x::Int) = callee(x) * 2        # kept, because the summary of callee is equal
  ```

  At the edit, `caller` has stored source and no machine code, and `callee` has no machine code.
  After the edit, `caller(1)` returns 2 with the stop of today. Stock Julia returns 200. The
  compile of the kept `caller` compiles the old `callee` again, because the old method instance
  of a changed method stays valid in Julia.
- **What is known.** The study `documentation/study/one-server/equal-summary/README.md` has the
  audit, a count, and two probes:
  - The count (`rule-4`): each rule but the rule for D3 takes away 21 kept method instances or
    fewer in a holder. The stop keeps 7,010, 18,525, 8,343 and 48,915 method instances in the
    four holders.
  - For D1, a rule over the stored type of the exception takes away none: each member that can
    throw stores the type `Any`.
  - For D3, a rule over the stored data takes away 0.2 to 13.9 % of the kept method instances,
    because the stored data do not tell a direct call from a name in the edges.
  - A forward closes D3 in a probe of one process and takes away none
    (`trace/old_instance_probe.jl`): the old code instance of the callee gets the machine code
    of the new code. With it, `caller(1)` returns 200.
- **A test part can not tell the old body from the new body.** A change of the sample puts
  `nothing; ` in front of a line (`write_change` in `drive.py`). No result changes. So "each test
  part passes" says nothing about a door. This plan adds a count of the old bodies that a process
  compiles, and that count is its test (decision 9).
- **This plan puts the rules and the forward into the stop of the tree**, tests the three points
  that the probe of the forward does not show, and measures the time and the memory again.
- **This plan gives no proof.** It closes each door that the audit found, and it adds a test
  that finds an old body. The places that the audit did not read stay open (section 7).
- **No change of Julia in this plan, and no change of a product.** After the stop of T4 the
  owner changed the rule: "change the rule that no change in Julia, it depends on the
  alternatives". So a change of Julia is an alternative that a comparison chooses or rejects,
  and not a rule. The code of this plan is in
  `documentation/study/one-server/holder-tree/` (`stop.jl`, `holder_tree.jl`) and in
  `documentation/study/one-server/equal-summary/trace/`, on the branch `one-server`. The Julia is
  the local branch `read-trace` as it is. The code of `src/` does not change. Nothing is pushed.
- **The base** is the stop of `plan/done/a-change-stops-at-an-equal-summary-in-the-tree-of-holders.md`
  with its runs `stop-s6a` and `stop-s6b`. Section 5 has its numbers and the numbers of the stock
  way.
- **The list of the steps is fixed.** A new step needs the word of the owner.
- **The owner judges the result.** This plan promises no number.

## 2. The words

- The **cone**, the **list**, **kept**, the **summary**, the **trace** and a **member** (a method
  instance of the list) are the words of the plan of the stop.
- A **changed method** is a method that the change replaced: a method with an equal signature is
  in its place.
- An **old method instance** is a method instance of a method that dispatch does not find, and
  that has a method in its place. The change of now made it old, or an earlier change did. Its
  **new method instance** is the method instance of the method in its place for the same types.
- The **new code** of an old method instance is the valid code of its new method instance.
- The **jump**: 14 bytes at the entry of old machine code that send each call to the new machine
  code. The stop has it.
- The **forward**: a write into a code instance that has no machine code. It gets the entry, the
  two flags for the form of the call, and the pointer of the call of the new machine code. This
  plan adds it.
- The **way back**: the kept callers of a member end again, and their callers too. They get new
  code as with no stop. The stop has it for a member whose test fails.
- To **name**: a method instance names a callee when its stored edges hold the callee.

## 3. The decisions

Each decision is proposed by the assistant.

1. **Each rule is in the function that makes the list** (`compute_stop`). The compiler child
   and the holder call that one function, so they make the same list, and no new data goes
   from the child to the holder. A method instance that one rule puts into the list is a member
   for each other rule. So the list grows until no rule adds a member. The rule of the copy of
   the stop is one of these rules.
2. **D1: the stored type of the exception.** A method instance of the cone that names a member
   goes into the list when old code of the member stores an exception type that is not `Any`.
   Inference holds more than the type of an exception only as a refined result, and the compiler
   never stores the type `Any` for a refined result (`widenconst`, `typelattice.jl:734-744`). So
   a caller of a member that stores `Any` got only the type.
   *Rejected:* a change of the compiler, which is exact. It needs a new build of each package
   file, and the rule takes away nothing in the sample. *Rejected:* a narrow test of the stored
   type. It needs a list of each kind of refined result, and this fork has a kind that stock has
   not (`Core.TypeEgal`).
3. **D2: a callee with no code instance.** A method instance of the cone that names a method
   instance of a changed method with no code instance from before the change goes into the list.
4. **D4: a generator of its own.** A method instance of the cone whose method has a generator
   that is not a standard one goes into the list. Each of the two lowerings of the front end makes
   a standard generator of its own type (found in T2).
5. **N1 and N2.** When a recursion group holds a member, each method instance of the group goes
   into the list. A method instance of the cone whose edge names a member as a method instance,
   and not as a code instance, goes into the list. The groups come from the stored edges of the
   cone and of the old code of the changed methods.
6. **D3 and D5: one rule for the old code.** After a load, this is true for each old method
   instance that a kept method instance names: each valid code instance of it leads to its new
   code.
   - A code instance with a constant result needs nothing. The test of the summary compares the
     constant.
   - A code instance with machine code gets a jump at its entry. The holder writes a jump at
     each such code instance, and not only at the first (D5).
   - A code instance with no machine code gets the forward.

   The rule also holds for each member of the list whose ended code a kept method instance names,
   when the method of the member is current (the second form of D3, found in T1). The forward
   then writes into the ended code, which keeps its last world.

   A compiler child can not write a forward: it has no new machine code before its exit. T1
   shows that the exit of a child can compile an old body into the file. That old body has
   machine code, so the holder writes a jump at its entry, as at each old entry. The stock check
   puts that code into the cache of its method instance, so the holder finds it after the check
   (`add_loaded_old_code!`, found in T2).

   The holder writes the jumps and the forwards after the test of the summaries, where it writes
   the jumps today. A compiler child and a part are forks of a holder, so they have them. When
   the holder can not make the rule true for a member, the way back runs for that member. The
   causes are: no new machine code, another form of the call, an entry that takes no jump, and a
   write that fails.
   *Rejected:* the rule over the stored data. It takes away 0.2 to 13.9 % of the kept method
   instances. *Rejected:* a trace of the direct calls. It is a change of the compiler, and with
   the forward it is not necessary.
7. **A later change.** A later change can end the code of an old method instance, when that
   code named a callee that changes now. Such a method instance gets no new code of its old
   method. Its new method instance is the member that the child compiles, as today
   (`find_new_instance`). When a kept method instance names the old one and the test of the
   member passes, the holder makes the ended code of the old method instance valid again, and
   the rule of decision 6 holds for it.
8. **The new machine code.** A compiler child marks each member with a kept caller for its
   compile today (`list_members_to_compile`). The holder tests that a member has new machine
   code when decision 6 needs a jump or a forward for it. Today it tests that only for a member
   with old machine code.
9. **The test is a count of old bodies.** Three counts, always on:
   - At the end of each load, a holder notes each code instance of each old method instance,
     with its entry and its pointer of the call. It also notes each ended code instance with no
     pointer of the call (found in T1, see below).
   - At its end, a part counts the code instances of old method instances that are not in the
     note, and the noted code instances that have another entry or pointer than in the note.
     These are the old bodies that the part compiled. A new code instance of an old method
     instance with no pointer of the call is counted apart: inference made it, and no call ran
     it (found in T1). The counts go into the facts of the part.
   - At a load, a holder counts the code instances of old method instances whose first world is
     after the world before the load. These are the old bodies that a file carries. The count
     goes into the facts of the holder. The list of the restore holds only code of the method
     instances of the file, so the count walks the old method instances (found in T1).

   With the stock walk and no stop, no part compiles an old body, so each count of compiled old
   bodies must be 0 there. The counts use the facts that a part and a holder write today. They
   add no file and no message.

   *Found in T1: a second form of the door D3.* Kept code can call the ended code of a member of
   the list directly, also when the method of the member is current. The JIT then compiles that
   ended code from its old source (`add_codeinsts_to_jit!`, `typeinfer.jl:2259`): it takes other
   code of the method instance only when that code has no earlier first world
   (`jl_codeinst_edges_sub`, `gf.c`). So the note holds ended code with no pointer of the call,
   and decision 6 holds for each such member (see there).
10. **The count of the rules goes away.** The option `--count-rules` and `count_rules!` leave
    `stop.jl` when the rules are in. Each rule has a count of the members that it adds. The
    record `rule-4` keeps the result of the count.
11. **Code of an old world gets the new code** through the forward, as it does through the jump.
    This follows the statement of the owner "one version of a function in a process", and
    decision 10 of the plan of the stop.
12. **The forward needs no change of Julia.** The three fields are atomic fields of a code
    instance that Julia code can write. The probe does that.

## 4. The steps

Each run of the tree is the run of the plan of the stop (`drive.py server` with
`config-platform-folders.json`, the store, only the reached parts, the level 1 of optimization,
the options `--infer-threads 16` and `--stop`), in one job of `bounded-run`, with the Julia of
`read-trace`. A run needs about 1.5 minutes. Each record goes into
`holder-tree/record/equal-summary/`.

### T1 The count of old bodies — done (2026-12-13)

1. Write the three counts of decision 9 in `holder_tree.jl` and `stop.jl`.
2. One run with no stop (`door-1a`), and one run with the stop of today (`door-1b`).
3. **The check:** with no stop, each count is 0 in each part and in each holder.
4. **The result:** the counts with the stop of today. They say how many times the door D3 opens
   in the sample, and if a file carries an old body.

**Done.** The counts are in `holder_tree.jl`, section "the count of old bodies", in the form that
decision 9 now gives. The records are `record/equal-summary/door-1a` and `door-1b`, each with an
empty store.

| The count | `door-1a`, no stop | `door-1b`, the stop of today |
| --- | --- | --- |
| Old bodies that the parts compiled, W0 / W1 / W2 | 0 / 0 / 0 | 0 / 0 / 0 |
| Old bodies that the parts only inferred, W0 / W1 / W2 | 0 / 2 / 2 | 0 / 0 / 0 |
| Code of old method instances that a load added | 0 in each holder | 1 in W2 |
| Code of old method instances that a compiler child selected, B2 / W2 | 1 / 7 | 1 / 7 |
| Noted code instances in W2 | 55,730 | 4,211 |
| Time of the note in a load | 87 to 126 ms | 95 to 161 ms |
| Edit to the last result, W0 / W1 / W2 | 2.1 / 17.5 / 35.8 s | 2.2 / 8.2 / 18.7 s |

- **The check passes.** With no stop, no part compiles an old body, and no load adds old code.
- **The door D3 opens once in the sample, in the compiler child of W2.** The load of W2 adds
  machine code of the old body of `setindex!(::Cell, ::MTaskExecution)`. The edit of W2 replaced
  that method. The child did not select this code. Its exit compiled it, as the probe case
  `later` shows: kept code with stored source calls the old method instance directly. So the
  file carries an old body. No part compiles an old body.
- **An old body that a part only infers.** With no stop, the part `test_file_workload` of W1 and
  W2 makes one code instance of an old method instance, with no source and no machine code. No
  call runs it. The cause is method lookup in this Julia. A replaced method stays in the method
  table, and the newer method beats it only by recency (`gf.c`, "the recency tiebreak"). For the
  signature `_apply_schema_parameters(::Core.TypeEgal{ListNode}, ::Type{ListNode{...}} where {...})`,
  lookup finds both methods, and neither covers the signature. So inference infers both bodies as
  possible callees. Dispatch at run time takes only the newer method. The count keeps such code
  apart (`old_code_inferred`).
- **A compiler child selects old code.** `changes_select` takes the valid code of each method
  instance of each method that no image holds, also of an old method. These code instances come
  from the processes of the holders. The load does not add them as new code. The count is the
  fact `select_old_code` of the child.

### T2 The rules over the stored data, and a jump at each old entry — done (2026-12-13)

1. Write the rules of the decisions 2 to 5 in `compute_stop`, with the loop of decision 1 and a
   count for each rule.
2. Write a jump at each old entry of a member, and the way back for a member with an old entry
   and no jump (decision 6, the part of D5).
3. Remove `--count-rules` and `count_rules!` (decision 10).
4. Add a check of the rules on a small case to the study (`holder-tree/check_rules.jl`): a
   recursion group, an edge with a method instance, a member that stores an exception type, and
   a callee with no code instance.
5. One run (`door-2`).
6. **The check:** each test part passes, and the stock check accepts the code of each file. The
   rules add the members that the count `rule-4` gives: none for D1, D2 and D4, and 21 or fewer
   for N1 and N2 in W2. The holders of B2 and W2 write 17 and 57 more jumps.

**Done.** The rules are in `compute_stop` (`add_by_rules!`, section "the rules of the list" of
`stop.jl`). The jumps are in `write_jumps!`. The count of the rules left `stop.jl`. The check is
`holder-tree/check_rules.jl`, and each of its 18 checks passes. The record is
`record/equal-summary/door-2`, with an empty store.

| The count | `door-1b`, the stop of T1 | `door-2`, the rules and the jumps |
| --- | --- | --- |
| Test parts: done / with a fail or an error | 46 / 0 | 46 / 0 |
| Code that the stock check refused | none | none |
| Members of the list, B1 / B2 / W1 / W2 | 6 / 2,776 / 102 / 922 | 6 / 2,776 / 102 / 937 |
| Members by a rule: D1 / D2 / D4 / N1 / N2 | | 0 / 0 / 0 / 15 in W2 / 0 |
| Recursion groups, B1 / B2 / W1 / W2 | | 5 / 43 / 2 / 68 |
| Kept method instances of W2 | 48,915 | 48,900 |
| Jumps, B1 / B2 / W1 / W2 | 1 / 402 / 31 / 205 | 1 / 419 / 31 / 265 |
| Members with more than one old entry, B2 / W2 | | 9 / 20 |
| Members that fail the test of the summaries | 0 | 0 |
| Old bodies that the parts compiled | 0 | 0 |
| Old bodies that the load added, and the jumps at them, W2 | 1, no jump | 1, 1 jump |
| Edit to the last result, W0 / W1 / W2 | 2.2 / 8.2 / 18.7 s | 2.3 / 8.1 / 19.1 s |
| Peak of the sum of Pss after the edit | | 2,837 MB |

- **The check passes.** Each part passes, and the stock check refused no code. The rules add
  what the count `rule-4` gave: none for D1, D2 and D4, and 15 members for N1 and N2 in W2. B2
  writes 17 more jumps. W2 writes 57 more for the more entries, 2 for the 2 new members of N1
  with machine code, and 1 for the old body that its file carries.
- *Found in T2: the old body of a file gets its jump only after the stock check.* A file holds
  the code of a foreign method instance that the exit of the child compiled (`new_ext` of
  `staticdata.c`). The stock check puts that code into the cache of its method instance
  (`scan_new_code!`, `jl_promote_ci_to_current`). `compute_stop` runs before the check, so it can
  not see the code. A new step `add_loaded_old_code!` runs after the check. It adds each code
  instance with machine code and a first world after the load to the old code of its method
  instance, for each method that dispatch does not find. The test of the summaries and the jumps
  then cover it. In `door-2` it adds 1 old body in W2, and W2 writes 1 jump at it.
- *Found in T2: two standard generators.* This Julia has two lowerings of the front end, and each
  one makes a standard generator of its own type: `Core.GeneratedFunctionStub` and
  `Base.SyntaxGeneratedFunctionStub`, as `Base.may_invoke_generator` reads them. The rule D4 now
  takes both as standard. The check found it: `@generated` in a script makes the second type. The
  count `rule-4` took only the first type as standard, and it found no generator of its own, so
  its numbers do not change.
- *Found in T2: the way back of a member with no new machine code.* The test of the summaries
  already ends the kept callers of a member with no new machine code or another form of the call
  (`stop_failed_no_new_machine_code`, `stop_failed_call_form`). So `write_jumps!` sends only an
  entry that takes no jump and a write that fails to the way back. A member with no kept caller
  needs no way back.
- *Found in T2: in one process no code is in an image.* So in `check_rules.jl` each caller of the
  cone is quiet code in the list. The check reads that no rule reaches the caller of a changed
  function with a plain result.
- **The rule N2 adds no member in the sample.** When it runs for a member, each method instance
  that names the member as an instance is in the list already, or there is none. The check of
  the rule in `check_rules.jl` shows that the rule adds such a method instance when it is not in
  the list.

### T3 The forward after a second change, in the small probe — done (2026-12-13)

1. Add a case to `trace/old_instance_probe.jl`: a callee whose old body calls a second function
   directly. A first change gives the callee a new body, and the forward is written. A second
   change gives the second function a new body. It ends the old code of the callee.
2. Write the rule of decision 7 in the probe, and run the modes `keep` and `forward`.
3. **The check:** with the rule, the kept caller returns the result of the two new bodies, and a
   call of the runtime with the old method instance does too. Without the rule, one of them
   returns an old result.

**Done.** The case is `second` in `equal-summary/trace/old_instance_probe.jl`. The old second
function and the old callee make the caller return 2. A new callee multiplies by 100, and a new
second function by 10. In the mode `forward`, the probe writes the jump of decision 6 at the
ended entry of the member, as `write_jumps!` does, and the rule of decision 7
(`hold_old_code!`). The second argument `without-rule` leaves the rule out.

| Mode | The kept caller returns | The runtime with the old method instance returns |
| --- | --- | --- |
| `stock` (the caller is not kept) | 2,000: the two new bodies | 10: the old callee |
| `keep` | 20: the old callee | 10: the old callee |
| `forward`, with the rule | 2,000: the two new bodies | 1,000: the two new bodies |
| `forward without-rule` | 2,000: the two new bodies | 10: the old callee |

- **The check passes.** With the rule, both calls run the two new bodies. Without the rule, the
  call of the runtime runs the old body of the callee.
- *Found in T3: the jump alone serves the kept caller.* After the second change, the old code of
  the callee is ended and has the machine code of the forward. The JIT compiles the kept caller
  with a call of that machine code, and the jump at its entry leads to the new code. Only the
  call of the runtime with the old method instance needs the rule: it finds no valid code, so it
  compiles the old body.
- The four cases of before give the results that the study has.

### T4 The forward in the holder

1. Write decision 6 for a code instance with no machine code, decision 7 and decision 8 in
   `stop.jl`, with counts: the forwards, the code instances made valid again, the members with
   no new machine code, and the members of the way back.
2. One run (`door-4`).
3. **The check:**
   - Each count of old bodies that a part compiled is 0 (T1). Each old body that a load adds
     gets a jump at its entry: the count `stop_loaded_old_code` equals the count
     `jump_at_loaded_code` in each holder (T2).
   - The stock check accepts the code of each file. This covers a file of a later change that
     names a code instance with a forward: the file of B2 comes after the load of B1, and the
     files of W1 and W2 come after B1 and B2.
   - Each test part passes.
4. **The result:** how many members get a forward, how many have no new machine code at the
   load, and how many kept method instances the way back ends.

**Stopped (2026-12-13) by section 6.** The code of T4 is in `stop.jl`: `write_forwards!`
(decision 6 for code with no machine code), `make_valid_again!` and the reason
`stop_old_instance` (decision 7), and the test of the pointer of the call in `test_summaries!`
(decision 8). The record is `record/equal-summary/door-4`, with an empty store.

| The count | B1 | B2 | W1 | W2 |
| --- | --- | --- | --- | --- |
| Members that get a forward | 1 | 15 | 0 | 17 |
| Members with no pointer of the call for the forward (decision 8) | 2 | 2 | 37 | 248 |
| of them, an instance of an old method | 2 | 2 | 37 | 246 |
| of them, with a signature that is not concrete | 2 | 2 | 37 | 247 |
| Kept method instances that the way back ends | 6,374 of 7,010 | 88 of 14,539 | 244 of 2,764 | 47,017 of 47,928 |
| Members by the reason `stop_old_instance` | 0 | 0 | 0 | 0 |
| Code that the stock check refused | none | 29 | 29 | 29 |

| The measure | `door-2` | `door-4` |
| --- | --- | --- |
| Edit to the last result, W0 / W1 / W2 | 2.3 / 8.1 / 19.1 s | 2.3 / 19.4 / 102.4 s |
| Peak of the sum of Pss after the edit | 2,837 MB | 7,323 MB |
| Test parts: done / with a fail or an error | 46 / 0 | 46 / 0 |
| Old bodies that the parts compiled | 0 | 0 |

- **Two conditions of section 6 hold.** Few members have no pointer of the call for the forward,
  but the way back for them ends most of the kept code: 91 % in B1 and 98 % in W2. The count
  `rule-4` gave this size for one such member low in the cone. The last result of W2 comes at
  102.4 s, later than with no stop (35.4 to 35.5 s). B1 is the parent of B2 and W1, so its way
  back also reaches them.
- **The members that stop the work.** Each is an instance of an old method with a kept caller.
  Its old code has no machine code, and nearly each has a signature that is not concrete. At the
  load its new code has no pointer of the call, so the forward has nothing to copy. A call of the
  runtime with such an instance compiles the old body (T3), so the way back runs.
- **The stock check refuses code below B1.** In B2, W1 and W2 it refuses 29 code instances of
  the file: the recursion group of `sync_document!` and the chain of `drain_changes!`
  (`stop-refused-*.tsv`). `door-2` had no refusal, and W0, which is below R, has none. The cause
  is not found.
- **The check of the loaded old body fails in W2.** The load adds 1 old body, and it gets no
  jump: the way back ended the new code of 166 members (`jump_no_new_code`), that one too.
- *Found in T4: the second form of D3 needs source.* `add_codeinsts_to_jit!` compiles ended code
  from its source, and infers the instance again in the current world when the code has no
  source. So for a member whose method is current, only ended code with source needs the
  forward. A first run of `door-4` without this took ended code with no source too: 2,093
  members of B2 then had no pointer of the call. That run is not kept.
- *Found in T4: the edges do not show a direct call.* The compiler stores an edge of a bare
  method instance for "regular dispatch" (`ForwardToBackedgeIterator`), so an edge does not tell
  a direct call from a call through dispatch. Only the source of a kept caller shows its direct
  calls.

**The way on, after the stop.** The assistant proposed a change of Julia in place of the forward:
the runtime (`jl_compile_method_internal`, `src/gf.c`) and the JIT (`add_codeinsts_to_jit!`,
`Compiler/`) compile only code that is valid in the world that they compile for. A caller of
the current world that asks for an instance of a replaced method, or for ended code, gets the
current code. A caller of an old world keeps the behaviour of stock. The jumps stay. The owner
asked "I want to make it correct, why not a change in Julia?", and to the proposal said "I agree
with the proposal". Section 6 gives this plan no new step, so the change of Julia needs a plan
of its own.

### T5 The check of the kept code — done as J4 of the plan of the change of Julia

1. ~~One run with `--check-stop` (`door-5`): a child infers the whole cone again and compares each
   kept method instance with its old code, as S5 of the plan of the stop did.~~ Done with the
   Julia of `current-code`, as the run `current-4`. There is no run `door-5`.
2. **The check — it holds:** no different summary, and the same 1 and 12 different sources in B2
   and W2 as `stop-s5a`.

### T6 The measure — done as J5 of the plan of the change of Julia

1. ~~One run with an empty store (`door-6a`), and one run with the full store (`door-6b`).~~ Done
   as the runs `current-5a` and `current-5b`.
2. **The result:** the edit to the last result, W0 / W1 / W2, is 2.2 / 8.2 / 18.3 s and 2.2 /
   8.1 / 18.5 s. The table is in section 6 of that plan.

### T7 The result goes into the study — done as J6 of the plan of the change of Julia

1. ~~Write the rules, the forward in the tree, the counts and the measure into
   `equal-summary/README.md`, and the options and the records into `holder-tree/README.md`.~~
   Done. The forward is in the study as the way that stopped.
2. ~~Update the lines of the study and of `plan/pending/README.md` that say that no rule is in
   the code.~~ Done.
3. ~~Move this plan to `plan/done/`.~~ Done.

## 5. The measures and their bars

The numbers are those of the records of the plan of the stop (1 MB = 1,024 kB). The stock way is
the bar in each measure.

| The measure | The stock way | The tree with no stop (`stop-s2a`, `stop-s2b`) | The stop of today (`stop-s6a`, `stop-s6b`) |
| --- | --- | --- | --- |
| The edit to the last result, W0 / W1 / W2 | 56.4 / 26.1 / 113.9 s | 1.9 / 17.4 to 17.6 / 35.4 to 35.5 s | 2.1 / 7.9 to 8.1 / 18.1 to 18.2 s |
| The three worktrees are ready, empty store and full store | 284.6 s | 86.8 and 12.5 s | 58.6 and 13.0 s |
| The peak of the sum of Pss after the edit | 12,033 MB | 5,613 to 5,889 MB | 2,793 to 3,129 MB |
| The sum of Pss at rest | 8,585 MB | 810 to 973 MB | 1,002 to 1,015 MB |
| The processor time after the edit | 301 s | 195 to 199 s | 40 to 41 s |
| The compiler child of W2 | | 29.0 to 29.3 s | 11.4 s |

What the rules and the forward can change:

- The rules of T2 add 21 members or fewer to a list of 922 for W2.
- The forward needs new machine code for each old method instance with a kept caller and no old
  machine code: 3, 140, 37 and 392 in the four holders. A child marks them today. T4 says how
  many have machine code at the load.
- A member with no new machine code ends its kept callers again. The count `rule-4` gives the
  size of that loss for one such member low in the cone: up to 99.8 % of the kept method
  instances of a holder.

## 6. What can stop the work

When one of these is true, the work stops at that step, and the report says what was found. The
plan gets no new step for a way around it.

- In T1, a part compiles an old body with no stop. Then the count does not measure the door.
- In T4, the holder can not write the forward into a code instance of an image, or the stock
  check of a later file refuses code that names a code instance with a forward.
- In T4, a part compiles an old body, or a file carries one, and the cause is not a door of
  this plan.
- Many members have no new machine code at the load, so the way back ends most of the kept code.
- With the rules and the forward, the last result of the large change comes later than with no
  stop (35.4 to 35.5 s).

## 7. Not in this plan

- A proof that the kept code is correct. Three places of the audit stay "not sure" with no rule:
  the form of the call with type parameters, the passes of LLVM that were not read, and the
  equality of two refined results. The lines that the audit did not read stay not read.
- A change of Julia: an exact rule for D1, a trace of the direct calls, and a walk that ends only
  the list.
- A push of a branch, a change of the tree `julia-compiler-server-1.14`, and the code of the
  product in `src/`. The selection of the code of a file (`changes_select`) is product code: if
  T1 shows that a file carries an old body, the report says so, and the selection does not
  change in this plan.
- A change of a signature, a deleted method, and a change of a binding or of a type: the stock
  walk stays for them.
- A write of a jump or of a forward while a thread runs code of the project.
- A change of the sample that changes a result.
- The whole platform suite, and the suites of the domains.
