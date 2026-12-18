# The way of each real edit is measured

> **Status (2026-12-18): done.** The owner approved the measure and its frame (section 2), and
> chose the commits of the series of after on 2026-12-18 (step 3). Each step is done; the results
> are in section 4.

## 1. The ask

Item 1 of section 3.13 of `the-compiler-server-meets-its-requirements.md` (R35): the way and the
time that each edit of a history of real commits takes, before and after the plans of the sources
of projectured-julia and omnet-julia (`plan/pending/the-top-level-of-the-sources-only-declares.md`
in each). The goal of those plans: no edit of the sources of the owner takes a way slower than
the small file of changes.

A session of its own implements those plans. This plan changes no file of projectured-julia or
omnet-julia, and no build environment of them.

## 2. The decisions

The owner, 2026-12-10:

- **D1. The count.** "Yes" to: the last 50 commits now, and the first 50 commits after the land of
  the plans of the sources, in the same way. The two series hold other edits, so the comparison is
  by the share and the time of each way, not commit by commit.
- **D2. The program.** "Yes" to: the omnet IDE, built for each commit of both repositories in
  time order. A commit that changes no package of the IDE gives "nothing changed"; the report
  counts those apart.
- **D3. The build tool.** "Yes, absolutely" to: each build uses the build tool of today, and
  only the sources come from each commit. The build tool of both repositories changed on
  2026-12-07 to the compiler server, so a commit of before that day builds in another way.

Proposed by the assistant:

- **P1. The commits.** Projectured: the last 50 commits up to `a66e1f5ac` that change a file under
  `source/` or `package/` (no merge commit; the history has none). Omnet: each commit up to
  `ae090fafb` that changes a file under `source/` or `package/`, after the time of the first of
  the 50. The steps go by the time of each commit (the committer date). The series starts with
  a first build of the state before the first step: projectured at the parent of its first
  commit, omnet at the last commit before that time.
- **P2. The build tool of today** is the files of these paths at the base commits
  (`a66e1f5ac`, `ae090fafb`): projectured `package/ProjecturedBuilder`, `source/tool/builder`,
  `tool/build-binary.jl`, `environment/build-compiler-server/Project.toml`; omnet `bin`,
  `source/tool`, `source/build`, `package/OmnetBuilder`,
  `environment/build-compiler-server/Project.toml`. `ProjecturedPrecompile` is a package of the
  IDE, so it follows the commits. Seven of the 50 projectured commits and two of the omnet
  commits change a file of the build tool.
- **P3. The compiler server** is CompilerServer.jl `2ba48aa` (tree `6475385`), as in the build
  environments of 2026-12-09, for both series.
- **P4. One build for each step**, from the build state of the step before, as a worktree that
  follows `main` does. A small file of changes carries each change since the last whole image,
  so the order counts.
- **P5. The place.** A worktree of each repository (`julia-worktree new`), and each build in the
  sandbox of `julia-worktree run <omnet worktree> --with <projectured worktree>`, so that the
  omnet worktree finds the projectured worktree as its sibling. The command has no
  `JULIA_LOAD_PATH`, as a build of the owner. One job of `bounded-run` with 8 cores runs the
  whole series.
- **P6. A row for each step:** the commit, its repository, its time, its subject; the way, the
  time and the reason of the line of `builds.txt`; the wall time of the build command; the
  largest resident size of one process of the build (`/usr/bin/time`); the exit code. A build
  that fails gives a row with its exit code, and the series goes on.

## 3. The steps

1. [x] The driver `bench/real_history.jl`: the list of the steps, the checkout of each step with
   the build tool of today, the build, and the rows. Done 2026-12-10. Its list for the bases
   `a66e1f5ac` and `ae090fafb` has 54 steps after the start state: 50 projectured commits from
   2026-12-03 08:31 to 2026-12-09 21:26 (UTC), and 4 omnet commits (`5878ae4fc`, `eafae2a50`,
   `e7007024f`, `6d933f027`). The start state is projectured `c82bd586e` and omnet `a874f01b3`.
2. [x] The series of before: a run of the driver; the rows in `bench/record/`; the summary in
   section 4. Done 2026-12-10. The rows are `bench/record/real-history-before.tsv`, with no
   subject of a commit, because the omnet repository is private. The manifest of the app folder
   that both series take is `bench/record/real-history-app-manifest.toml`: the one of the main
   checkout of omnet-julia of 2026-12-10.
3. [x] The series of after, when the plans of the sources are landed: the first 50 commits after
   the last land, with the same build tool, the same compiler server and the same manifest of the
   app folder; the comparison in section 4.

   **Changed by the owner, 2026-12-18.** The plans of the sources landed on 2026-12-17, and no
   50 commits came after the land. A new run of the 54 steps of before can not show the effect of
   the removed loops, because it builds the sources of before, which hold them. The assistant
   proposed the commits after the removal of the loops (step 4 of the plan of the sources of
   projectured, `8982cf753`, 2026-12-10 22:27), and the owner said "Yes". The frame of the run:
   - The bases are `main` of 2026-12-18: projectured `c680aa61c`, omnet `3c52b57e3`. With
     `--count 27` the list holds each commit of projectured after `8982cf753` that changes a
     source, so 40 steps: 27 of projectured, from 2026-12-14 12:23 to 2026-12-17 19:23 (UTC),
     and 13 of omnet. The start state is projectured `49a634f91` and omnet `8ddfb715a`.
   - **A merge is a step.** The history of before had no merge, and the driver left merges out.
     Since 2026-12-17, three merges of projectured change sources (`b7de62806`, `83b28f815`,
     `f3a8d01dd`), and the omnet commits after them were written against them. So the driver
     now lists each commit of the first-parent line, merges too: the states that a worktree that
     follows `main` sees. The list of the series of before does not change (checked: the same
     54 steps and the same start state).
   - The build tool is that of today (D3): the files of the build tool at the bases. The compiler
     server is CompilerServer.jl `45d0847`, which the build environments of both repositories
     name on 2026-12-18; it holds the fast way of a declaring macro call. So the series differs
     from the series of before in the sources, the build tool and the compiler server, and the
     reason of each whole image names its cause.
   - The manifest of the app folder is the one of the series of before. It is equal to the one of
     the omnet main checkout of 2026-12-18 (161 packages, the same versions).
   - Done 2026-12-18; the rows are `bench/record/real-history-after.tsv`, in the form of the rows of
     before; the comparison is in section 4.

## 4. The results

### The series of before (2026-12-10, 11:04 to 12:28)

The setting: one run, one job of `bounded-run` with 8 cores, the omnet IDE, CompilerServer.jl
`2ba48aa`. Other jobs ran on the machine: the load average of one minute was 1.4 to 33.0, median
5.5, from 11:34 to 12:28 (steps 7 to 54), and up to about 23 before (steps 0 to 7).

| way | builds | time of a build | sum | largest process |
|---|---|---|---|---|
| the first build (step 0) | 1 | 714.8 s | 714.8 s | 8.9 GiB |
| a file of changes | 32 | 14.9 to 96.4 s, median 59.9 s | 1,768.7 s | 2.9 to 14.4 GiB |
| the whole image, from the image of before | 9 | 115.9 to 436.6 s, median 229.2 s | 2,340.9 s | 5.6 to 16.7 GiB |
| nothing changed | 13 | 1.9 to 4.0 s | 29.6 s | 1.0 GiB |

- "Time of a build" is the time of the line of `builds.txt`: the build command of
  CompilerServer.jl. The wall time of `bin/build_omnet_ide` is 2 to 7 s more for each build.
  "Largest process" is the largest resident size of one process of the build (`/usr/bin/time`).
- **9 of the 54 edits (17 %) took the whole image, and they took 57 % of the build time of the
  54 edits** (2,340.9 of 4,139.2 s). No build failed.
- **The cause of each whole image** (the reason in `builds.txt`):
  - 7 builds (steps 4, 5, 10, 15, 18, 20, 37): a loop at the top level that exports the names of
    one module from another runs again (id D2, a statement that evaluates code). The loops are
    `KernelModule.jl:15` and `ProjecturedKernel.jl:56` in 5 builds, and
    `ProjecturedPrecompile.jl:13`, `PlatformModule.jl:16` and `ProjecturedPlatform.jl:91` in the
    other 2. Step 4 of the plans of the sources removes such loops.
  - 2 builds (steps 47, 48): the macro call `@projection_template` at the top level of
    `MathToSyntax.jl` (9 calls) and `FsmToSyntax.jl` (2 calls). The build classes such a call
    as "other" (id X). The plans of the sources count this macro as one whose call declares
    (their rule D1: its expansion defines methods and runs no code of the program at the load),
    and no step of them changes these calls. So this cause stays after the plans, unless the
    build learns what such a macro declares. The guard of the sources lists these macros:
    `TOP_LEVEL_DECLARING_MACROS` in `test/kernel/layering/CheckTopLevel.jl` of projectured
    (19 macros and `@enum`), `OMNET_DECLARING_MACROS` in `test/toplevel.jl` of omnet.
- The 13 commits with nothing changed change only the build tool, which stays the one of the
  base commits, the recorded calls, or test packages.
- A file of changes carries each change since the last whole image. On the IDE it took 14.9 to
  96.4 s, against 7.8 to 9.1 s on projectured (section 3.4 of the overview). In steps 21 to 36,
  after the whole image of step 20, it took 57.3 to 96.4 s, and its largest process was 13.7 to
  14.4 GiB.

### The series of after (2026-12-18, 09:54 to 13:21)

The setting: the frame of step 3, two runs of the driver, each one job of `bounded-run` with 8
cores.

- The main run (09:54 to 12:08, a cap of 24 GiB) built steps 0 to 40. In steps 6 and 7 the kernel
  stopped processes of the job for lack of memory (10:14, 10:16, 10:25, 10:27): the trial of the
  file of changes, and then the trial of the process from the image of before. So these two steps
  took the whole image because of the cap. The load average of one minute was 0.7 to 36.6,
  median 4.1.
- A second run (12:35 to 13:21, a cap of 40 GiB) built steps 6 to 11 again (`--steps 6:11`), from a
  whole image at step 5. Step 11 takes the whole image in both runs, so each step after it starts
  from the same state. The load average was 1.7 to 7.2, median 2.6.
- The rows take steps 6 to 11 from the second run and each other step from the main run.

| way | builds | time of a build | sum | largest process |
|---|---|---|---|---|
| the first build (step 0) | 1 | 740.3 s | 740.3 s | 9.9 GiB |
| a file of changes | 29 | 8.6 to 474.9 s, median 84.0 s | 3,310.5 s | 1.3 to 37.4 GiB |
| the whole image, from the image of before | 9 | 182.6 to 833.5 s, median 466.5 s | 3,920.0 s | 6.0 to 38.9 GiB |
| nothing changed | 2 | 1.9 s | 3.8 s | 1.0 GiB |

- **9 of the 40 edits (22 %) took the whole image, and they took 54 % of the build time of the
  40 edits** (3,920.0 of 7,234.3 s). Before: 9 of 54 (17 %) and 57 %.
- **No whole image comes from a loop or from a declaring macro call**, the two causes of before.
- **The cause of each whole image** (the reason in `builds.txt`):
  - 4 builds (steps 5, 11, 29, 31): H2, a change of only the docstring of a module
    (`IntentModule`, `McpLogModule`, `CellModule`, `ClipboardModule` and `TerminalModule`).
    CompilerServer.jl `7eedfe3` on `main` carries such a change in a file of changes; `45d0847`,
    which the build environments name, does not.
  - 2 builds (steps 19, 26): D1, a definition whose evaluation in the program of before defines
    other methods than the program holds (`CodeExecution.jl:518`, `FileCut.jl:452`).
  - 1 build (step 17): C3, a `using` whose name leaves its module (`LegacyTestRunnerToWidget.jl:31`).
  - 1 build (step 25): X, a top-level form of the kind other (`JsonView.jl:193`) whose evaluation
    wrote the global `Base.LOADING_CACHE`.
  - 1 build (step 9): the trial of the file of changes needed more than the cap of 40 GiB, and the
    kernel stopped it at 13:06 and at 13:09.
- **A file of changes grows with large edits.** It carries each change since the last whole
  image, and most commits of this series are the parts of step 5 of the plans of the sources, which
  change many files each. After the whole image of step 5, the largest process took 24.4 GiB in
  step 6 (304.2 s), 36.1 GiB in step 7 (474.9 s) and 37.4 GiB in step 8 (414.6 s), and the trial of
  step 9 passed 40 GiB. A whole image other than step 9 took 182.6 to 604.8 s with 6.0 to 18.7 GiB.
  So after many large edits a file of changes costs more time and much more memory than the whole
  image, and the build does not see this before it starts.
- **A small edit stays fast.** 17 files of changes had a largest process under 8 GiB: 8.6 to
  110.3 s, median 64.3 s. Just after a whole image, an edit took 8.6 to 11.6 s (steps 10, 27, 28,
  30), and at the start of the series 26.3 to 28.1 s (steps 1 to 4).
- The two series differ in the sources, the build tool and the compiler server, and the commits of
  after are larger than those of before. So the comparison is by the causes of the whole images, not
  by the times.

## Not in this plan

Item 2 (the build names each top-level form of the kind "other") and item 3 (the base image of
the outside packages) of the split of 2026-12-10.
