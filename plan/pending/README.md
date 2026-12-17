# The plans of this work

- `the-compiler-server-meets-its-requirements.md`: the overview of how the package meets the
  requirements of `documentation/requirement/requirements.md`, mechanism by mechanism, and in
  which order.
- `each-need-of-the-agentic-cycle-has-an-upstream-item.md`: the list of the changes that an
  efficient development cycle of coding agents needs in Julia and Revise, with the issue or the
  pull request of each one, the notes, and the drafts that are ready to post.
- The analysis of one compile that the processes of a machine share is a design document in
  discussion: `documentation/design/shared-compile.md`.
- `the-probes-show-whether-the-shared-compile-holds.md`: the probes that try the claims of the
  design of the shared compile, and measure what the requirements want, before it is decided.
- `a-change-only-adds-and-each-process-shares-what-did-not-change.md`: approved by the owner
  (2026-12-10), and no step after its measure started. The plan of the cycle of an agent on the idea "immutable code" of the owner: a
  test is a copy of the process of its worktree, that process is a copy of the process of
  `main`, an edit adds definitions, a function compiles one time for the machine, and a change
  runs only the tests that it reaches. It holds the discussion, the measure of what a copy
  writes (`documentation/study/copy-writes/`) and a small change of the collector of Julia.
- `the-probes-show-whether-a-tree-of-holders-holds.md`: approved by the owner (2026-12-11);
  the four probes with no change of Julia are done, and the probe H4, the threads in a fork,
  is done on a local branch of Julia (2026-12-12). The probe H5 is done with no change of
  Julia (2026-12-12): a parent that empties the leaf cache before its freeze removes its cost.
  The kernel run of the probe H6, the whole tree, is done (2026-12-12): the tree uses about a
  fifth of the memory at rest and is fast for a small change, but its compiler child compiles
  all the stale code, so a medium or a large change takes 4 to 11 times longer than the cycle of
  today. The owner then asked for a tree that beats the cycle of today in each measure: the
  probe H7 (2026-12-12) does, with a compiler child that compiles only the calls that the parts
  need, one time. Step 4 of H6, the platform suite, is not started. The probes that try
  the design of the owner of 2026-12-11: a tree of holder processes that only load from the
  store and fork, with the compiler, a test part and an application as a fork at each level.
  They measure time, memory and sharing. The study is `documentation/study/one-server/`.
- The plan of the stop of a change at an equal summary is done (2026-12-13):
  `plan/done/a-change-stops-at-an-equal-summary-in-the-tree-of-holders.md`. A change of the body
  of a method ends the code of each caller today. The plan put a stop into the compiler child and
  the holder of the study: a list of the code that needs new code, the other code of the cone
  valid again, and a jump from old machine code to new machine code. The list comes from a trace
  that the compiler writes for each caller, on a local branch of Julia. With the stop, the last
  result of the large change comes 18.1 to 18.2 s after the edit, against 35.4 to 35.5 s, and the
  peak of memory after the edit is 2,793 to 3,129 MB, against 5,613 to 5,889 MB. The proof that
  the kept code is correct is open: the owner said that we return to it. The study is
  `documentation/study/one-server/equal-summary/`.
- The plans of the doors are done (2026-12-13):
  `plan/done/the-stop-closes-each-door-that-the-audit-found.md` and
  `plan/done/a-caller-of-the-current-world-gets-the-current-code.md`. An audit of each place that
  reads a callee found five doors where kept code can differ from new code. The rules over the
  stored data close four of them in the stop. The fifth, a call with the old method instance of
  a changed method, is closed by a change of Julia on a local branch `current-code`: a caller of
  the current world that asks for an instance of a replaced method, or for ended code, gets the
  current code, and a caller of an old world keeps stock behaviour. With it, no part and no load
  makes an old body, the stop keeps the same code, and the last result of the large change comes
  18.3 to 18.5 s after the edit. A forward of the new machine code into the old code instance was
  tried first, and it stopped: for some members it had nothing to copy.
- The plan of the three places that were not sure is done (2026-12-13):
  `plan/done/the-three-places-that-are-not-sure-get-a-check-or-a-read.md`. The stop compares the
  whole form of the entry of the old and the new code (N3) and the refined result as an object
  (N5) at each load. In the platform sample, neither check refuses a member, and the stop keeps
  the same code with the same times. A read of LLVM 23.1.4 and of the JIT path, and a probe, show
  that no pass and no option of the tree changes the entry of a code instance (N4).
- The plan of the read of the places that the audit did not read is done (2026-12-13):
  `plan/done/the-places-that-the-audit-did-not-read-get-a-read.md`. The read found two more
  doors, and a probe shows each. A generated body keeps the expansion of a macro of an old world
  (D6). In an image, `ExpandAtomicModifyPass` of Julia copies a callee of the function of an
  atomic modify into the caller, with no trace entry (D7). One case is not sure: new code of a
  file and a jump that fails (N6). The two plans below put a rule for each into the stop. The
  proof that the kept code is correct stays open.
- The plan of the rules of D6, D7 and N6 is done (2026-12-14):
  `plan/done/the-stop-closes-each-door-that-the-read-found.md`. The rule of N6 is in `stop.jl`:
  new code of the loaded file that names a member with no jump ends at the load. The rule of D7
  is a change of the compiler on the local branch `atomic-copies`: the trace of a caller names
  each callee that the pass of an atomic modify can copy. Each probe gives the result of stock
  with the rules, and each part ends with `done` when each jump fails (option
  `--refuse-jumps`). The plan stopped at its measure: the first form of the rule of D6 put a
  large test function into the list, and the last result of W1 came 33 % later. The plan below
  did its measure and its text.
- The plan of the exact form of the rule of D6 is done (2026-12-14):
  `plan/done/the-stop-compares-the-body-that-a-generator-gives.md`. The compiler stores, in the
  trace of a code instance, each body that a generator gave: the local branch
  `generated-bodies`. After a change, the stop runs the generator again and compares, and a
  member goes into the list only when the generator gives another body. The compare leaves out
  the field `has_image_globalref`, which holds a fact of the process (the owner's yes). In the
  platform sample, the stop keeps the same code as before the rules, no kept method instance has
  a different summary, and each measure holds its bar: the last result of the large change comes
  18.8 to 18.9 s after the edit. The text is in the study `equal-summary`, "The rules of D6, D7
  and N6".
- The plan of the exit of the compiler child is done (2026-12-14):
  `plan/done/the-exit-compiles-the-code-of-the-tests-at-level-0.md`. In the large change, one
  partition of LLVM with one test function, `test_widget_tree`, took 5.83 s of the 7.0 s of the
  exit. A change of Julia on the local branch `image-levels` gives each function of an image the
  level that its module declares, as the JIT does, with partitions of its own for each level.
  The option `--test-level 0` gives the module of the tests level 0. The tests of Julia pass as
  on `generated-bodies`, and a fault of the fork in the partition path is fixed on the branch.
  In the platform sample, each part gives the same result, the stop keeps the same code, and the
  last result of the large change comes 14.6 to 15.1 s after the edit, in place of 18.8 to
  18.9 s. The text is in the study `holder-tree`, "The exit of a compiler child".
- The plan of the part `test_file_workload` is done (2026-12-14), and its change is on `main` of
  projectured-julia (`63869d9e4`):
  `plan/done/a-workload-step-waits-only-for-what-the-window-declares.md`. The part ended last in
  W1 and W2 and waited for about 90 % of its 5.6 s. A step now waits until one look sees the
  window quiet, in place of 0.25 s of quiet. A shorter tooltip delay changed the code that the
  workloads run, so the workload keeps the defaults of the pointer. In the platform sample, the
  part takes 2.4 to 2.6 s, each part gives the same result, and the last result of the medium and
  the large change comes 3.2 to 3.7 s earlier. The text is in the study `holder-tree`, "The waits
  of a workload".
- `plan/done/the-record-of-a-code-names-all-that-the-compiler-used.md`: done (2026-12-15). The
  compiler records each thing that it used and that an edit can change, and the keep of correct code
  decides from that record only. It repaired the four faults that stopped step T1 of the next plan.
  The load of a file of changes takes up to 15 % more time, which the owner accepted.
- The plan of the tree of holders in daily work is done (2026-12-17):
  `plan/done/the-tree-of-holders-runs-the-tests-of-the-kernel-and-the-platform.md`. It brought the tree from the
  study into the package, and `tool/run-tests.jl --tree` of projectured-julia uses it in the edit loop and before
  a land, for the suites of the kernel and the platform. With three worktrees, the last result comes 26 s after an
  edit in the median, in place of 111 s, and a run before a land takes 95 s in place of 640 s. It is better than the
  cycle of today in each measure, and the counts are the same. After a new root, the first requests are slower than
  today. Its map is `documentation/design/edit-to-result.md`.
- The plan of the faster apply is done (2026-12-16): `plan/done/the-apply-evaluates-only-what-an-edit-touched.md`.
  The first work after an edit evaluated 1,921 expressions again, and took 10 to 165 s. With the rule "the top
  level of the sources only declares", a record of what each expression used is enough, so an edit evaluates only
  the expressions that it touched. The work takes 1.5 to 3.6 s for the four edits of the study, and 6.5 s in the
  median for real commits.
- The rule of the sources of projectured and of omnet, "the top level only declares", has its
  plans in those repositories: `plan/pending/the-top-level-of-the-sources-only-declares.md` in
  projectured-julia and in omnet-julia. The overview holds the part of this package in its
  sections 3.13 and 3.14.
- The plan of the progress on the console is done (2026-12-07):
  `plan/done/a-build-shows-what-it-does.md`. The console shows the stages of a build and one
  line that moves, so that no stage is silent.
- The plan of the switch of projectured and of the omnet IDE to this package is done
  (2026-12-07). It is in projectured-julia:
  `plan/done/projectured-and-the-omnet-ide-build-with-the-compiler-server.md`. Its section 11
  names what it left open.

The plan that first built this package is
`contrib/reactive-compiler/plan/pending/compiler-server-on-julia-master.md` on the branch
`merged-next` of `levy/julia`. Its design is `compiler-server-outside-julia.md` in the same
folder.
