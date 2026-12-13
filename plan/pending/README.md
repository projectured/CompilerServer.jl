# The plans of this work

- `the-compiler-server-meets-its-requirements.md`: the overview of how the package meets the
  requirements of `documentation/requirement/requirements.md`, mechanism by mechanism, and in
  which order.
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
- `a-change-stops-at-an-equal-summary-in-the-tree-of-holders.md`: stopped at S5 by its
  section 6 (2026-12-13); S1, S2, S4a, S3 and S4 are done. With the stop, the last result of the
  large worktree comes 18.0 s after the edit, against 35.6 s. The check of S5 finds 1 and 6 to 12
  kept method instances with a different source, none from the change: the stock compiler gives
  another source when the code of a callee comes from the same inference run than when it comes
  from the cache. S6 and S7 did not run. A change of the body of a method ends the code of each caller today. The plan
  puts a stop into the compiler child and the holder of the study: a list of the code that needs
  new code, the other code of the cone valid again, and a jump from old machine code to new
  machine code. The list comes from a trace that the compiler writes for each caller: its callees
  with a copy and its callees with a value. That is one change of Julia, on a new local branch.
  The plan measures the time and the memory on the platform sample. The study is
  `documentation/study/one-server/equal-summary/`.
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
