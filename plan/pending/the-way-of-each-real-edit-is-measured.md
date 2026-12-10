# The way of each real edit is measured

> **Status (2026-12-10):** the owner approved the measure and its frame (section 2). Step 1 is
> done; step 2 is in work.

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
2. [ ] The series of before: a run of the driver; the rows in `bench/record/`; the summary in
   section 4.
3. [ ] The series of after, when the plans of the sources are landed: the first 50 commits after
   the last land, with the same build tool and the same compiler server; the comparison in
   section 4.

## 4. The results

None yet.

## Not in this plan

Item 2 (the build names each top-level form of the kind "other") and item 3 (the base image of
the outside packages) of the split of 2026-12-10.
