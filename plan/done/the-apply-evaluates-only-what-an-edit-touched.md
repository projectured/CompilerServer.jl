# The apply evaluates only what an edit touched

> **Status (2026-12-16): done.** Two bars did not hold at first: the memory of a holder after ten commits (see A3),
> and the apply of B2 and W2, because of one function of projectured (see A5). The owner answered
> "yes, make both changes and continue with A7" to the question for the two changes and for the move of the memory
> limit to step T2 of the plan of the tree. With both changes, each bar holds. The replay takes 62 of 77 states,
> which is 80.5 %: the margin is one state. The owner answered "Yes" to the question for the steps A1 to
> A7 on local branches, with no merge and no push. The owner asked for the plan: "write the plan for the faster
> apply. But also note that projectured and omnet are moving towards only having definitions at the top
> level. See the other agents' work".

This plan belongs to
[the tree of holders runs the tests](../pending/the-tree-of-holders-runs-the-tests-of-the-kernel-and-the-platform.md).
Its step T5 compares the tree with the cycle of today. With the apply of today, the tree loses that
comparison.

## 1. The problem

The **apply** is the first work after an edit: it brings the changed text into the program. It takes
most of the time of an edit, and almost none of that time is the edit itself.

```julia
# the edit changes the body of this function
get_theme_defaults(T) = ...

# so this constant must get a new value
const _PAD = get_theme_defaults(WidgetTheme).container_padding

# and this one must not be touched
const _LIMIT = compute_limit(3)
```

The apply must find `_PAD`. Today it evaluates each such expression of the program two times, once in the
program of before the edit and once in the program of after it, and compares the two results. The kernel,
the platform and their tests have 1,921 such expressions. For the edits of the study, almost no result
differs.

**The goals of the session**, in the words of the owner: "more efficient use of resources and shortening
the development cycle" (2026-12-10), "we need to beat the stock method in every measure" (2026-12-12), and
"correctness is important" (2026-12-13).

## 2. The facts

Words: an **expression** is an expression at the top level of a source file. Its **result** is the code that
a macro gives, or the value of a constant. The **record** of an expression names each method, each global and
each module that its evaluation used.

### 2.1 Where the time goes

[The study](../../documentation/study/one-server/holder-tree/README.md) defines the edits B1 to W2: each changes
3 to 5 method bodies, and no result of another expression differs. The run had 8 cores, and other jobs ran on
the machine (`rules-2`, 2026-12-15). The last two rows come from the replay of T1, on the sources of November.

| Edit | the apply | results of before | results of after | check of the load order |
| --- | --- | --- | --- | --- |
| B1, the first edit of the holder | 9.7 s | 0.2 s | 6.5 s | |
| W1, medium | 17.5 s | 6.4 s | 7.9 s | |
| B2 | 21.4 s | 6.5 s | 11.5 s | |
| W2, large | 165.2 s | 6.6 s | 13.2 s | 134.3 s |
| W1, on a holder that took a commit with a new struct | 24.7 s | 11.3 s | 10.7 s | |
| the commit `c1debf831`: a new struct and two new functions in a test file | 151.6 s | 12.0 s | 17.6 s | 117.5 s |

**The real commits are worse than the edits of the study.** For the 17 commits of projectured that the replay
took, the apply takes 26 s in the median, with a minimum of 6 s and a maximum of 150 s. The whole compiler
child takes 32 s in the median. So the apply is about 80 % of it.

The evaluation of the edit itself takes 0.1 to 0.3 s. 2 to 3 s of each apply is other work: 1.3 to 1.4 s of it
reads the list of all expressions from 1,187 files again.

**From the edit to the last result** of the 10 sample parts of the platform:

| Edit | the normal way (the study) | the tree of the study, with its own small apply | the tree of now, with the apply of `src/` |
| --- | --- | --- | --- |
| W1 | 26.1 s | 8.5 s | 31.9 s |
| W2 | 113.9 s | 15.1 s | 195.2 s |

The conditions differ, so this is no exact comparison: in the study, three worktrees got their edits at one
time. In the last column, one edit ran alone with 8 cores, and other jobs ran on the machine.

### 2.2 Why the apply evaluates so much

`src/record.jl` has the rule that this plan needs: an expression keeps its result when the edit touched
nothing of its record. Four things stop this rule:

- **F1. The record does not come back.** The root makes it one time. Each edit ends a part of it, and nothing
  makes that part again. After B1, 775 of the 1,972 expressions have no record. Each later edit evaluates
  them two times.
- **F2. Some edits end the whole record.** The rule knows what the definition of a method, a macro, an
  `export` or a `using` can touch. A new type or a constant is "of a kind that the record does not bound".
  Then all results of that holder go, for each later edit. 39 of the
  100 commits of the replay add, change or remove the line of a type or a constant.
- **F3. 770 expressions share one entry** that says "type inference ran". An edit that touches one method
  query of any of them touches all 770. B1 changes 3 methods, and this entry alone made the apply evaluate
  about 770 expressions.
- **F4. The check of the load order deletes the program.** A new or changed expression must give the same
  result at its own place in the load order, where nothing after it exists. The check deletes each later
  method, one by one: 47,391 methods for W2. It runs for each changed expression that holds a macro of the
  program, also for a function with `@computation` in its body.

### 2.3 The rule of the sources

The owner decided on 2026-12-10 that the top level of the sources only declares. The plans are
`plan/pending/the-top-level-of-the-sources-only-declares.md` in projectured-julia and in omnet-julia, and the
rule is `PAR-TOP-LEVEL-DECLARES`. The state on 2026-12-16:

- **Steps 1 to 4 are on `main` of both repositories** (`8982cf753` and `ed16e29ce`). The list of the forms
  that break the rule is empty for `source/` and `package/` of projectured. A guard in each test package
  keeps it empty.
- **Step 5, no global value that can change in place,** is in work on the branches `top-level-state`.
  On that branch of projectured, 54 of 571 such values are left to change, and 6 stay.
- **The guard does not read the test files** that a test package includes. The tree tracks these files too.

What the rule means for the apply, counted at the state of 2026-12-14:

| The 1,921 expressions that the apply evaluates again | count |
| --- | --- |
| a call of a macro that declares: `@document` 511, `@projection` 171, `@iomap` 114, and 16 other macros | 997 |
| a method with a macro of the program in its body, such as `@computation` | 510 |
| a constant | 399 |
| **an expression that runs code:** 3 loops and 12 globals with no `const`, all in test files | **15** |

So the rule does not remove this work by itself: 1,906 of the 1,921 are declarations. It gives something
better. **A declaration changes one known thing with one name.** So the rule of the record can hold for each
edit, with no end. The long-term design says the same: "no form changes an object that a form before it made"
(section 13 of `an-agent-gets-a-cheap-cycle-and-a-user-gets-a-fast-application.md` in projectured-julia).

**The replay of T1 measured the old sources.** 97 of its 100 commits are from before step 4 reached `main`. It
ended at state 38, with 21 states refused. 16 of the 21 were refused only because of loops at the top level. The
other 5 have another reason: the docstring of a module (2), a new module in a test file, the text at the top of
a test file, and a method that a later expression overwrites.

## 3. The design

Each expression that depends on other definitions has its result and its record, for the program of the
holder of now. An edit works on these, and not on the whole program:

1. The child evaluates the changed expressions, and notes what they changed: methods, names, values.
2. It evaluates again only the expressions whose record names one of these things, and compares the new result
   with the kept one. An expression whose result differs is a change too, and step 2 runs again for it.
3. For each changed expression, the record says whether its evaluation used something that comes later in the
   load order. Only then the expensive check runs, and only for those later things.
4. The holder loads the file of changes. Then a fork of it makes the results and the records that are missing,
   beside the tests.

### The decisions (proposals of the assistant)

- **D1. An expression declares, or it runs code.** It declares when it is a method, a macro, a type, a constant,
  a module, a `using`, an `import`, an `export`, or a docstring, and when a macro call expands to only such
  expressions. The child looks at the real expansion, so it needs no list of macros. The plan "a declaring
  macro call takes the fast way" does this for methods, and this plan adds types and constants.
- **D2. An expression that runs code keeps the way of today.** When an edit changes one, the child evaluates all
  expressions again and names it in the output. The package stays correct for each Julia source. The speed is
  for sources that follow the rule.
- **D3. What a declaration touches.** A method: the queries that it can answer, as today. A type: its name and
  its constructors. A constant: its name. A module: its name, and the list of the names of its parent.
- **D4. A constant can run code that writes into another value,** for example `const _X = register!(TABLE)`.
  The rule of the sources forbids it, but another source can do it. So when an edit evaluates a constant or a
  macro call, the child compares each global value that can change in place, before and after. A value that
  changed touches each expression that used it. Step 5 of the sources makes this list short.
- **D5. The record holds the question that inference answered.** In place of the one shared entry, an
  expression keeps each call for which it asked inference for a type, with the answer. After an edit, the child
  asks the question again when a method query of it was touched. The same answer keeps the result.
- **D6. The check of the load order reads the record.** When the evaluation used nothing that a later
  expression defines, its result is that of its place, and the check ends. Else the child hides only the later
  things that the record names, and evaluates again, until it uses no later thing.
- **D7. A fork of the holder makes the missing records after each load.** An edit that comes before the fork
  ended evaluates the missing ones itself, as today. So the next edit never waits, and is never wrong.
- **D8. The rule of the reach serves only an expression with no record.** This rule searches the names in the
  text to find what an edit can reach. Today it reaches each of the 1,921 expressions for each edit, and for W2
  it started the whole comparison a second time. A Julia that makes no record still needs it.
- **D9. A loop gets a print of only its own definitions.** Today its print holds all names of the module
  around it. So an edit that adds a function to a test module makes the loop look different, and the edit is
  refused. States 5 and 6 of the replay show this. I found the cause by a read of the code, and A2 tests it.
- **D10. The test files follow the rule of the sources.** The guard also reads the files that a test package
  includes, and the 15 expressions change: a `const` before 12 globals, and 3 loops written out. This is work
  in projectured-julia, on a branch of its own. The steps before it do not wait for it.
- **D11. The bar of T1 counts the sources of now.** The replay of T1 runs again with the new apply. A state that
  was refused only because of an expression that the rule removed counts apart, with its reason. The bar of
  80 % is for the other states. This changes a bar that the owner approved.
- **D12. A file of changes carries the docstring of a module.** Today the edit is refused. 9 of the 100 commits of
  the replay change such a docstring, because it lists the files of the module. The file already carries each
  other docstring.

**Not chosen:**

| The other way | Why not |
| --- | --- |
| Evaluate the 1,921 expressions on 8 processes at the same time | It makes the same useless work about 6 times faster, with the processor time of today. F4 stays. |
| Make the whole record again after each edit | 20 s of one processor for each edit, and an edit that comes early waits. |
| Trust the rule of the sources, with no record | A constant still depends on the functions that it calls. The rule says what an expression changes, not what it uses. |
| Delete the later methods in one batch | It needs a change of Julia, and still works on the whole program. |

## 4. The steps

Each step ends with a commit, and with the **check** below.

**The check of each step.** The apply has a mode that also evaluates each expression that the record kept,
and names each one that differs (`RC_RECORD_CHECK`).

- The small test of the holder: all pairs of edits and 100 random chains, with this mode: 0 differences.
- The four edits of the study on projectured, with this mode: 0 differences.
- The suite of CompilerServer, with both Julias.

### A1 The check of the load order reads the record

1. The child records the uses of each changed expression that has a result. The record and its reader are in one
   process here, so the record holds the methods and the globals themselves.
2. The check compares these uses with the place of each definition (D6).
3. A test for each case: a constant that uses a later function, a macro call that sees a later method, and an
   expression that uses nothing later. The old check runs beside the new one in the test, with the same answer.

**The bar:** the check takes at most 1 s for W2 and for `c1debf831`. Today it takes 134 s and 118 s.

**Done (2026-12-16, `50fd7b6`; the code is `src/order.jl`). The bar holds:** the check takes 0.02 s for W2 and
0.04 s for `c1debf831`. The whole apply of W2 takes 43.8 s in place of 165.2 s.

- **The check of the step.** The small test of the holder passes: each edit, all pairs, and 100 random chains
  (898 tests), with 0 differences. The four edits of the study give 0 differences. The suite passes with both
  Julias. One test of the suite failed one time with the new Julia, and the cause was the test: it read a
  table of the runtime after the walk that it checks, and the runtime can move that table between the two.
- **How it works.** The evaluation of a changed expression runs with the record of uses. A walk goes from these
  uses through the code that ran, and finds each method and each name that comes later in the load order.
  When there is one, the check hides only these things and evaluates again, until no new one comes. The
  old way stays for an evaluation that throws, and for a Julia with no record.
- **The small test has five new edits:** a constant that uses a later function, a macro call that uses a later
  function, a constant that reads a later constant, and two that must pass. The old way runs beside the new
  one in this test, and both give the same answer.
- **Found, and not repaired:**
  - The record does not hold a call that finds no method when the code catches that error. So a constant that
    asks "does this call work?" in a `try` gets no new look at its place.
  - As the old way, the new one does not see a constant that only holds a function whose one definition comes
    later, such as `const H = later_function`.
- **A gain for the other steps.** The evaluation of a docstring listed all names of its module, and it is left
  out now, because its value is always the name. B1 now touches 1 entry of the record and keeps the results of
  each of its 1,921 expressions. B2 still touches the shared entry of F3.

### A2 A declaration touches only what it declares

1. The classes of D1, with the expansion of macro calls that give types and constants.
2. What each class touches (D3), and the comparison of the values that can change in place (D4). First measure
   the time of this comparison at the state of now. When it takes more than 0.3 s for one edit, compare only
   the values that the evaluated code can reach by its record.
3. The print of a loop (D9).

**The bar:** a commit that adds a struct or a constant keeps each result that it did not touch.

**Done (2026-12-16, `486f7bc`; the values that can change in place are in `src/values.jl`). The bar holds:** an edit
of projectured that adds a struct and a constant keeps each of the 1,972 results. Its apply takes 3.8 s in
place of 20.6 s. Before step A4, it still touched the shared entry of F3.

- **The classes of D1.** The expansions of the macros of projectured hold only declarations, with one exception:
  `@enum`, which has 2 uses.
- **The values of D4.** The program has 629 values that can change in place, in 136 modules. One comparison of all
  of them takes 0.1 s, below the limit of 0.3 s, so the child compares all of them. The evaluation of all
  1,972 expressions changes 3 of them, and one expression does it: `_ITW_PROJECTION` in
  `ImageToWidgetTest.jl`.
- **A decision of the implementation: a write into another value is refused.** The new edit "a constant that writes
  another value into a table" showed an older fault. The file of changes does not carry such a write, so the
  holder kept the old table, and nothing named it. Now the child refuses the edit with its reason, also when
  no record exists. A7 counts how many commits this refuses.
- **The print of a loop (D9).** The old code refused the edit "a name near a loop", and the new code takes it. So the
  cause that I read in the code was the right one.
- The small test has five new edits for this step.
- **Found, and not repaired:** an edit of only the docstring of a macro counts as an edit of the macro. The commit
  `c4bd737bc` changes 4 lines of such a docstring. The child evaluated each call of the macro again and compiled
  19 methods, in 15 s. The result is correct.

### A3 The record comes back

1. The request `record` of a holder gets a form that evaluates only the expressions with no record.
2. The holder starts it in a fork after each load, and takes its answer (D7).
3. The comparison leaves out the rule of the reach when each expression has a record (D8).

**The bar:** W1 after 10 commits takes at most 20 % longer than W1 as the first edit. The holder has at most
20 MB more alone.

**The code is done (2026-12-16, `b8cd42b`). The bar of the time holds. The bar of the memory does NOT hold.** In the
small test, the record after a load evaluates 4 to 6 expressions, in about 0.25 s.

**The measure** (2026-12-16, 5 cores): one holder takes ten commits of projectured from 5 to 8 December, one after
the other. The small edit of the study runs before them, after five and after ten. Then a new root starts from the
same sources.

| The small edit, the whole work of the compiler child | first run | second run |
| --- | --- | --- |
| as the first edit of the holder | 7.65 s | 7.73 s |
| after 5 commits | 7.45 s | 7.56 s |
| after 10 commits | 7.88 s | 7.92 s |
| in a new root with the same sources | 15.15 s | 8.35 s |

The apply is 2.8 to 2.9 s of it each time. The ten commits took 9 to 17 s each.

**The memory that the holder has alone** goes from 40 MB to 344 MB. A holder of the new root has 41 MB. The three
causes, from a probe in the load:

| Cause | size | does it grow with each commit? |
| --- | --- | --- |
| The new records and results (this step) | 21 MB for the ten commits | 1 to 6 MB each |
| The loads: the new code, the parses of the changed files, and the pages that the first load writes | about 130 MB | 3 to 9 MB each, and 27 MB for a commit with 71 new methods |
| Garbage of one load | 145 MB | no: later loads use the same pages again |

The garbage has one cause. A file of changes gives a name of the holder a new meaning, for example the type of a
closure. Then Julia unpacks the source of each method of the module, for each such name, and no collection runs
between the names. **A small collection after each name would remove it:** in a copy, the holder has 186 MB in place
of 329 MB after nine commits, and this part of the load takes 150 ms in place of 315 ms.

**Made on the word of the owner (2026-12-16, `b510779`):** the install collects its garbage after a name, when there
is more than 16 MB of it. **The whole check of this commit passes:** 923 tests of the small holders (all pairs of
edits, and 100 chains with a new seed), 510 tests of the suite with each Julia, 155 holder tests in the suite, and
the four edits of the study in the check mode, with 0 results that differ.

**The limit of the memory moves to T2 of the plan of the tree,** also on the word of the owner. P2 of that plan
replaces a holder that is too large, and T2 measures it.

- **The check mode found a fault in the record, and it is repaired.** A file of changes can hold the code of a
  function while no image holds the instance of its call. The record then named only the instance, and nothing
  touched it when that code ended. Now the record goes through the code to each thing that it uses.

### A4 Each expression has its own questions to inference

1. Count why each of the 770 expressions has the shared entry: the evaluation asked for a type, or the process
   compiled code with a use that has no entry.
2. The record of the question and its answer (D5).

**The bar:** B1 evaluates at most 60 expressions again. Today it evaluates 768.

**Done (2026-12-16, `835d9ab`, `b23a2f2`). The bar holds:** B1 evaluates 0 of the 1,972 expressions. B2 evaluates 103,
and W2 evaluates 31. No expression of projectured has the shared entry now.

- **The cause of F3.** 762 of the 770 expressions asked inference on one path: a macro asks for the type of a call.
- **A decision of the implementation, in place of the question of D5.** The record holds no question and no
  answer. It holds the entries of the code that inference kept for its answer. So an edit that can change the
  answer touches the expression, and the child evaluates it again. The comparison of the results decides.
  The child asks no question two times, and the record needs no new kind of entry.
- An expression that runs inference itself, with an interpreter of its own, still gets the shared entry. The
  test of the suite has one of each kind.
- **The check of A2 to A4:** the small test passes with each edit, all pairs and 100 random chains (914 tests), with 0
  differences. The four edits give 0 differences. The suite had one failure with both Julias. Its
  expectation named the old shared entry, and `12fc6f1` corrects it.

### A5 The rest of the apply

The holder keeps the list of all expressions in memory, so the child reads only the changed files again. The
comparison of the edit with the record looks only at the functions that the edit changed. The file of changes
carries the docstring of a module (D12), with an edit of the small test for it.

**The bar:** the apply takes at most 4 s for B1 and W1, 6 s for B2, and 8 s for W2, on 8 cores.

**The code is done (2026-12-16, `7eedfe3`, `3cc67a6`). The bar holds for B1 and W1, and it does NOT hold for B2 and W2.**

| Edit | the apply, on the sources of now | the bar | the apply, when one function of projectured changes (below) |
| --- | --- | --- | --- |
| B1 | 1.4 s | 4 s | 1.4 s |
| W1 | 1.4 s | 4 s | 1.5 s |
| B2 | **10.7 s** | 6 s | 2.6 s |
| W2 | **11.6 s** | 8 s | 3.3 s |

**The cause is one function of projectured.** 9.3 s of B2 and of W2 is one expression, `_ITW_PROJECTION` in
`ImageToWidgetTest.jl`. It calls `get_theme_defaults` for 17 theme types. That function calls
`get!(table, T) do … end`, and the `get!` of this table holds a direct call into C. Julia must compile each function
with such a call, also in a process that only interprets. So it compiles the function, with type
inference, for each of the 17 types. Of the 9.0 s of compile in all 1,972 evaluations, this function has 8.7 s.

**The change that the last column measures,** in `source/platform/style/Theme.jl` of projectured: read the table
with `get`, compute the value, and store it with `table[T] = value`. It also shortens the record of the root,
from 21 s to 12.1 s. **Made on the word of the owner** on the local branch `theme-defaults` of projectured-julia
(2026-12-16, `8e31a9b85`).

- **The holder keeps the parses.** A child read all files again, for 1.3 s. Now this takes 0.11 s. The parses cost the
  root holder 100 to 190 MB one time, and all holders and forks share them. The memory that a holder has alone
  after an edit is 48 MB for B1 and 30 MB for W1. Before this step it was 53 MB and 26 MB.
- **The comparison of the edit with the record** takes 0.06 to 0.11 s, so this item needed no work.
- **The check of A5 passes** (`3cc67a6`): 923 tests of the small test with all pairs and 100 random chains, 510 tests of
  the suite with each Julia, and 0 differences in the four edits.
- **The docstring of a module (D12)** is in the file of changes. The small test has two new edits for it, and it
  compares each docstring and its line after each edit. This comparison found an older fault: a documented
  function that moved kept the old line of its docstring in the holder. It is repaired.

### A6 The test files follow the rule

D10, on a branch of projectured-julia. First count the expressions of the test files with the guard, because
the 15 are only those that the apply evaluates again. The land needs the word of the owner, and it must not
meet the work of the branch `top-level-state`.

**Done on the branch `test-files-declare` of projectured-julia (2026-12-16, `70c463267`, `15e69a6a6`). It is not on
`main`.** The suites of the kernel and the platform gave 245,230 pass in 396 parts, with one part that failed: the
test of the guard expected that the guard does not read `test/`. It is corrected, and it passes. The suites of the
eight other changed packages gave 3,528 pass in 87 parts, and the ten changed parts of the umbrella 3,848 pass, with
no failure. The guard counts 140 forms in 123 test files, not 15:

| The forms | count | what the branch does |
| --- | --- | --- |
| a text in quotes at the top of a file that documents nothing | 103 | it is a comment now |
| a global with no `const` | 16 | it has a `const` and a name in upper case |
| a loop | 5 | 3 are methods now, and 2 are on the known list |
| a condition or an `include` with a condition, in the 6 files of `test/suite/` that are also scripts | 10 | on the known list |
| an `__init__` that starts the SDL library | 2 | on the list of the work of a process |
| a call of a macro that the guard did not know | 4 | `@document_preset` and `@gesture_set` are on its list |

So 12 forms are on the known list, each with its reason, and each one counts as broken in the umbrella test
`test_top_level`. The branch merges with `top-level-state` with no conflict (`git merge-tree`).

### A7 The measure

1. The four edits of the study, two runs: the parts of the apply, and the time from the edit to the last result.
2. The replay of T1 with the new apply (D11), with the comparison with a fresh load at each tenth state.

**The bar:** the last result comes before that of the normal way: 26.1 s for W1, and 113.9 s for W2. No
comparison shows a difference.

**Point 1 is done (2026-12-16, `b510779`, 8 cores). The bar of the last result holds**, in both runs:

| Edit | the apply | from the edit to the last result of the 10 parts | the tree before this plan | the normal way (the study) |
| --- | --- | --- | --- | --- |
| B1 | 1.5 to 1.7 s | 10.4 to 10.9 s | | |
| W1 | 1.6 s | 10.4 to 10.9 s | 31.9 s | 26.1 s |
| B2 | 2.3 to 2.4 s | 13.7 to 13.9 s | | |
| W2 | 3.5 to 3.6 s | 25.5 to 26.0 s | 195.2 s | 113.9 s |

The bars of A5 hold too, with the change of `get_theme_defaults` in the sources. The records of a holder are made
beside its 10 parts, as in real work. Each of the 100 runs of a part passed, and each state has the same 396 checks.
The conditions of the last column differ: in the study, three worktrees got their edits at one time.

**Point 2 is done (2026-12-16). The bar of 80 % holds: a file takes 62 of 77 states, which is 80.5 %.** The
other 23 of the 100 states count apart:

- 20 states are refused only because of an expression that runs code at the top level and that the rule of the sources
  removed from `main` (D11).
- 3 states (92 to 94) have no root before them. The commits `1c51ff74d`, `8c05bc617` and `bc8b64c8a` do not load from
  their sources, with any Julia ("cannot declare ProjecturedPlatform.AgentModule constant; it was already declared as
  an import"). The change of 91 to 94 is one change in four commits, and it counts as one refused state.

The states 1 to 91 ran on `b510779`, and the states 95 to 100 on `8dfb98e`, with a root at `287c10e63`.

**The 15 refused states:**

| Why | States | Can it occur on `main` of now |
| --- | --- | --- |
| a changed call of a macro whose expansion is a constant and a method (`@gestures`, `@command`), with loops | 46, 47, 49, 50 | yes: the macros are the same |
| a `using`, or a name of it, leaves its module: stock Julia can not take it back | 48, 55, 91 to 94, 100 | yes |
| a new module in a test file that exists, and two later edits of it | 26, 27, 29 | yes (section 7) |
| a text before `using Test` at the top of a test file | 5 | yes (section 7) |
| a constant writes into the value of `_THEME_DEFAULTS` in place | 83 | yes: 1 commit of 100 |
| an expression of another form in the root file of a package | 96 | yes |
| loops, and five constants with calls that run code | 89 | no |

**The comparisons with a new process show no difference of the program.** There are six, at the states 15, 30, 51, 68,
78 and 99. Three kinds of lines differ, and none is a fault of the
program:

- 12 functions that also differ between two new processes: the hash of an enum, and tests with a macro that makes a new
  value for each expansion;
- the number in the name of a closure type, which depends on the order of the evaluations;
- the text line of 3 to 11 closures, which is 1 to 2 lines away. `include` of this Julia evaluates syntax trees with the
  exact place of each expression, and the apply evaluates an `Expr`, which knows only the place of a line. This shows
  in the trace of an error. It is open (section 7).

**One report of the check was no fault of the keep.** After the state 67, the record of one valid code instance named a
method that the edit deleted. The edges name a method itself when the compiler did not infer that match of a call,
because the result of another match was already `Any`. Such a call uses dispatch at run time, so Julia does not end
the code when that method goes. A small program shows the same with the default Julia. The check
`list_stale_entries` no longer reports such an entry, and the test of the holder has this case (`8dfb98e`): the next
edit that ends the code compiles it again.

**The time.** For the 62 taken states, the compiler child takes 13.5 s in the median and at most 51.8 s. In the first
replay it was 32 s and 165 s. The apply is 6.5 s of it in the median, and at most 35.5 s (26 s and 150 s before). The
record of a state takes 8.6 s in the median, beside the tests. Each of the runs of a sample part passed.

This plan goes to `plan/done/`, and T2 of the plan of the tree continues.

**The design document has the new text (2026-12-16, `d968ed3`):** `documentation/design/architecture.md`, "The trial
spares a form by the record of what it used".

## 5. The stop

The work stops and I report, with no repair that this plan does not name, when:

- a bar does not hold;
- the check names an expression that the record kept and that differs, and the cause is not a fault in the code
  of this plan;
- a step needs a change of Julia.

## 6. What this plan does not promise

- **The whole edit.** The apply is a part of it. The other work for W1 takes about 14 s in the last run
  (inference, machine code, the load, and the 10 parts), so W1 goes from 31.9 s to about 18 s. An open test
  session with Revise answers a request for one part in 3 to 5 s (`CLAUDE.md` of projectured-julia). T5
  decides whether the tree beats that for small edits.
- **An edit of a macro such as `@document`** evaluates each of its 511 calls again, as it must. With 8 ms for
  one expression this takes about 4 s.

## 7. Not in this plan

- The packages of omnet. They follow the same rule with the same guard, and the tree takes them in a later plan.
- A new module in a file that exists (1 of the 100 commits), and a changed text at the top of a test file. These
  edits stay refused, and a whole build takes them.
- The build of an image with `src/`. It uses the same apply, so it gets faster too, but this plan does not
  measure it.
- The exact text line of a closure (A7). The apply would evaluate syntax trees, as `include` does.
- A file of changes that carries a changed call of `@gestures` or `@command` (A7).
- A merge into `main` or a push. Each needs the word of the owner.
