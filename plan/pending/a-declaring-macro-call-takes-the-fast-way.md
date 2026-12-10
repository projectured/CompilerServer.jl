# A declaring macro call takes the fast way

> **Status (2026-12-10):** in progress on the branch `declaring-macro`. Step 1 is done. The owner
> approved the plan, with no land.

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
   - A `nothing` at the end of an expansion is the symbol `:nothing` in a quoted block. The
     classification skips it, as it skips a line number.
   - A callable object method and a method with a `@generated` mark take A6, as a written method
     of that kind.
2. [ ] The gate `test/gates/declaring_macro.jl` (P5).
3. [ ] The report `other-forms.txt` and the count in `builds.txt` (P4).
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
