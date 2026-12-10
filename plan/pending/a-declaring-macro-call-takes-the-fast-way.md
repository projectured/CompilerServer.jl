# A declaring macro call takes the fast way

> **Status (2026-12-10):** in progress on the branch `declaring-macro`. Steps 1 to 3 are done. The
> owner approved the plan, with no land.

## 1. The ask

Item 2 of the split of 2026-12-10 (section 3.13 of `the-compiler-server-meets-its-requirements.md`,
R30): the build names each top-level form that it classes as "other", with its file and its line,
so that the guard of the sources of projectured and omnet and the build can not differ without
notice.

The problem. The build classes a top-level form by its syntax (`SourceDiff.entry_kind`). A macro
call that wraps no definition, such as `@projection_template Name Type (p, doc) -> ...`, is
"other" (id X). When such a call changes, the build evaluates it with the check of the written
pages. The evaluation replaces the methods of the call, the check finds a write to a `Method` of
the image, and the build writes the whole image. In the series of before of
`the-way-of-each-real-edit-is-measured.md`, this gave 2 of the 9 whole images (steps 47 and 48).
The guard of the sources counts such a call as a declaration (its rule D1), and the plans of the
sources do not change these calls.

The size, measured on 2026-12-10 in a process of the image of the omnet IDE, by a full expansion
of each top-level macro call of kind "other" of the files of `source/` and `package/` of both
repositories, in the module that defines the macro (no `@testset`, no `@doc`):

| the forms of the expansion | calls | macros |
|---|---|---|
| methods only | 285 (74 %) | `@projection_template` 211, `@forward_vector_protocol` 30, `@rst_indented` 20, `@rst_flat` 12, `@_printer_only` 7, `@adapt_map_protocol` 3, `@static` 1, `@forward_protocol` 1 |
| constants and methods | 56 (15 %) | `@gestures` 54, `@compile_ahead` 2 |
| a form of kind "other" among them | 44 (11 %) | `@domain` 11, `@enum` 11, `@command` 7, `@gestures` 6, `@unit` 5, and 4 others |

## 2. The decisions

The owner, 2026-12-10:

- **D1. The fast way too.** "include the fast way too": item 2 also makes an edit of a call of a
  declaring macro take a file of changes, not only a report.
- **D2. The build expands the call.** "Yes" to: the build expands a macro call to learn whether it
  only declares. No list of macros: the build checks the real expansion, so it works for each
  package, and it can not differ from the guard without notice.

Proposed by the assistant:

- **P1. Where and when the expansion runs.** In the apply, for a changed top-level form of kind
  "other" that is a macro call: one full expansion (`macroexpand(mod, e; recursive = true)`) in
  the module of the form. The evaluation stays that of today: the form as a whole, as the loader
  evaluates it.
- **P2. What counts as declaring, in this plan: methods only.** When each form of the expansion is
  a method definition, the change takes the id of a method change (A1, A2, or A6 as for a written
  method), and the check of the written pages does not run for it, as for each method change. A
  call whose expansion holds another form keeps X. The kind `:other` is already in the method class
  of the apply (`RC_METHOD_KINDS`), so the removal of the methods of the call of before needs no
  new code. Rejected for this plan: constants and types in an expansion, because the apply gives an
  item one class, and a constant (C1) or a type (B) in a group with methods needs more (see "Not in
  this plan").
- **P3. A macro that writes when it expands stays slow.** A macro function can write a value of
  the program when it runs, such as a table of names. The expansion of P1 runs inside the check of
  the written pages; when it writes a word of the image, the change keeps X, and the way of today
  decides.
- **P4. The report of the whole program.** The process that prepares the next builds after an
  image (`changes_results`) reads each item of the tracked files, and a copy of it already expands
  each call of a macro of the program (`rc_image_results`, `rc_results!`). That process
  writes `other-forms.txt` into the build state: one line for each top-level form that stays
  "other" after P1 and P2, with its file, its line, its id (X or D2) and its head (the macro, the
  function of a call, or the head of the form). The line of `builds.txt` of that build gets the
  count (`other_forms=N`). A build by a file of changes leaves the file as it is: its reason
  already names each form of kind "other" that it met.
- **P5. The tests.** Unit tests of the classification. A gate `test/gates/declaring_macro.jl`: a
  small project with three macros: one whose expansion holds methods only, one whose expansion
  holds a call, and one that writes a table when it expands. An edit of a call of the first gives a
  file of changes; an edit of a call of each other gives the way of today; each program equals a
  fresh load of its sources (R20).
- **P6. The check on real edits.** Steps 46 to 48 of the series of before, built again with the
  branch, with `bench/real_history.jl`: the edits of the calls of `@projection_template` (steps 47
  and 48) take a file of changes. The `other-forms.txt` of the first build of that check names the
  44 calls of the table above, and no call of a macro of the first row.

## 3. The steps

1. [x] The classification by expansion in the apply (P1, P2, P3), with its unit tests. Done: the
   section "the macro calls that define methods" of `src/child.jl`, and `pages_start!` in
   `src/pages.jl`. The unit suite passes, 503 tests. Facts of the work:
   - One check of the written pages holds the expansions of all changed calls of one apply, so one
     fork serves them. The pass runs only when the apply has no refusal. A process with no armed
     check (no owner map) keeps X for each call.
   - The evaluation of a call that took an A id uses the stored expansion, not the call. So the
     macro function runs once, inside the check. A second run outside the check could write a word
     that no check sees. This changes P1, which kept the evaluation of the whole form.
   - A `nothing` at the end of an expansion is the symbol `:nothing` in a quoted block, and the
     hygiene of a real expansion makes it a global reference (`MacroApp.nothing`). The
     classification skips each of these forms, as it skips a line number.
   - A callable object method and a method with a `@generated` mark take A6, as a written method
     of that kind.
2. [x] The gate `test/gates/declaring_macro.jl` (P5). Done: 6 builds in about 3 minutes. Facts of
   the work:
   - A fault of the check of the written pages, which the gate found. Julia counts the start of a
     process as a full collection, so the first `GC.gc(true)` of a process gives a quick one. The
     objects that the start of the process wrote then stay in the remembered set of the collector
     (`Base.Workqueues`, the parser of `Base.TOML_CACHE`, `Base.atexit_hooks`, and 30 more). The
     collections at the end of the check take them out, their headers differ, and the check
     refuses the edit. The check of an expansion is often the first collection of the process of
     the changes, so it met the fault at each build. The fault is on `main` too, for the first check
     of a process. The correction: `pages_start!` asks again for a full collection when its first
     request gave none. A probe in a process of the system image of Julia showed the same bits.
   - A file of changes alone does not show the way of a call: in the gate, the check also accepts
     the evaluation of a changed call of kind X that replaces methods. So the gate reads the line of
     the expansions in the log of the process of the changes, and the reason of each whole image.
     The whole image of step 47 of the series came from a write to a `Method` that the check did not
     accept; step 4 shows the effect of this plan on that edit.
   - The gate compares only the last entry of the two lists that the calls fill: a whole image from
     the image of before applies the sources of now on top of the program of before, so a list
     keeps its old entries, as in the gate of the task storage.
3. [x] The report `other-forms.txt` and the count in `builds.txt` (P4). Done: `rc_other_forms` in
   `src/child.jl`, its call at the end of `changes_results`, and the field `other_forms=N` of each
   build that writes an image. The unit suite passes, 509 tests, and the gate checks the list after
   each image. Facts of the work:
   - The file is `<app>.build/base/other-forms.txt`, beside the owner map and the results of the
     image. A line is `id<TAB>file:line<TAB>head`, for example
     `X	…/MacroApp/src/calls.jl:3	@with_call`.
   - The id is the one that the rule of the apply (`rc_classify`) gives to a change of the form: X,
     D2, C5 (a form of kind other in a root file) or F1 (a module option).
   - The expansions run in the results process itself, as its last work, and not in its copy. An
     expansion can write a value of the program, and that process uses the program no more after
     it. This changes P4, which named the copy.
   - The list does not check what a macro writes when it expands. So a call of such a macro is not
     in the list, but an edit of it keeps X (P3). A check for each call needs a copy of the process
     for each call; the list does not pay for it.
4. [ ] The check on real edits (P6), and the result in section 4.

Each step is one commit on the branch `declaring-macro`. The land on `main`, and the update of the
build environments of projectured-julia and omnet-julia after it, need the word of the owner; the
session of the sources hears of an update before it.

## 4. The results

None yet.

## Not in this plan

Constants and types in an expansion (`@gestures`, `@enum`, `@domain`: 100 calls); the comparison
of `other-forms.txt` with the list of the guard of the sources, which is on the side of the
sources.
