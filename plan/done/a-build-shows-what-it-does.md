# A build shows what it does

> **Status (2026-12-08): done, landed and pushed.** The owner asked for it on 2026-12-07
> ("yes, the clock is enough, write the short plan"), approved it on the same day with its
> proposed decisions ("yes, approved, land and push, don't overtest it, it's just logging"),
> and started it ("yes, start the progress plan now"). Each of the 6 steps is done. The owner
> approved the land and the push on 2026-12-08 ("yes, land and push all three"): `main` of
> CompilerServer.jl has the commits `ef45c5f` to `40226e3`, and `main` of projectured-julia has
> the commit `42338f5cf`. A build environment shows the progress after it takes the new commit
> with `Pkg.update("CompilerServer")`; each output then makes its first build one time more.
> Four decisions of the plan changed in the work, each with its reason at its step: P2 and P3
> (step 2), P5 (step 4), and the place of the description of the binary in P6 (step 5).

## 1. The problem

A build by the compiler server prints nothing while it compiles. The first build of
projectured of 2026-12-07 took 738.3 s. Its console got about 155 lines: the first ones in
the first seconds, the last ones in the last seconds, and nothing for about 12 minutes
between them. So a user can not tell a build that works from a build that hangs, and does not know
how long the wait is.

The owner, 2026-12-07: "the user should be able to follow what the build is doing, not as a
debug tool but to be able to tell it's progressing and have a gut feeling what's happening."
And: "I would like to see a line that moves but there should not be a large silence, e.g. 27
seconds for loading the sources, if progress is possible it would be great".

## 2. The goal

- The console shows the stages of a build in plain words, one line for each stage, with its
  time when the stage ends.
- One line moves. It changes each second in each stage. A stage with a count shows the count.
  A stage with no count shows a clock, beside the time of the same stage in the last build.
- The first line says which way the build takes, why, and how long that way took the last
  time.
- A build puts about 10 lines on the console. The details are in a file.
- The time and the memory of a build stay as they are.

A first build, as the plan wants it. The times are those of the build of 2026-12-07, and the
count of the compile is an example:

```
Building projectured: the first build. The last one took 12 min.
  Bundle the libraries                  1.5 s
  Compile the dependencies              7.7 s
  Load the sources                       27 s
  Compile the program        6,400 of 21,000 functions, 5 min 10 s    <- this line moves
  Write the image
  Prepare the next builds
  Link and check the start
Built build/projectured in 12 min 18 s. It starts in 0.57 s.
Details: build/projectured.build/build.log
```

A build after an edit:

```
Building projectured: 2 changed files. The last such build took 7 s.
  Compile the changes                   6.7 s
Built build/projectured in 7 s.
```

## 3. The facts

Read on 2026-12-07 in CompilerServer.jl `e990a5a` and projectured-julia `604fee1fe`.

1. **One function runs each child process of a build.** `executable_run`
   (`src/executable.jl`) gives the standard output and the standard error of the child to a
   log file of the build state (`loaded.log`, `process.log`, `results-process.log`).
2. **A child reports the end of each step, and nothing during a step.** It prints one line
   `EL <step><tab><seconds>` on its standard output.
3. **The record of the builds holds the time of each step of each build,** with the way of
   the build (`builds.txt` of the build state). The first build of projectured of 2026-12-07:
   the app folder 1.5 s, the package files 7.7 s, the load 27.0 s, the compile 543.9 s, the
   save 69.3 s, the link 2.7 s, the results process 81.3 s.
4. **`executable_build` knows its way and the reason before the work starts:** the first
   build, a file of changes, the whole image, or nothing to do.
5. **The load is a loop over the tracked packages** (`rc_load_tracked`, `src/loader.jl`). A
   count of packages is at hand.
6. **The compile is a loop over the roots of a pass.** The count of the roots is known at the
   start of the pass (`image_compile_groups!`, `src/image.jl`).
7. **The save is one call into the image writer of Julia** (`image_write`). It has no step to
   count without a change of Julia.
8. **The results process works through a list.** Its log names 2,711 candidates for that
   build. Not read: if its loop has the count at its start.
9. **The console of a first build holds two long texts.** The bundle step prints each library
   and each artifact with its size, about 60 lines. The builder of projectured-julia prints
   the description of the binary before the build, about 55 lines (`Executable.jl`), and the
   program holds the same description (`--build-info`).
10. **The omnet IDE builds with the builder of projectured-julia.** A change of that builder
    serves the two programs.
11. **No requirement names what the console shows.** R30 asks for reports in the records.

## 4. The requirements

- **Serves R36,** a new requirement that this plan writes (P1). Its measure is the longest
  time with no change of the console in a build. Today: about 12 minutes in a first build of
  projectured, by the times of fact 3.
- **Costs R3 and R4:** a report and a line that is drawn take time and memory. The plan
  reads the cost from the record of the builds (P8, step 6). The trade is right when the
  times of the stages stay as they are, because a build that looks dead gets a stop from its
  user.
- **R20 is not traded:** the plan changes no product.

## 5. Decisions

Of the owner:

- **D1 (2026-12-07).** One line moves, and no stage has a large silence.
- **D2 (2026-12-07).** "yes, the clock is enough" for the stage that writes the image. So this
  plan changes nothing in our Julia.
- **D3 (2026-12-07).** "don't overtest it, it's just logging". So the tests of this plan stay
  small: a few unit tests of the code that draws, no new gate case, and no run that only
  measures the cost. The reading of the assistant: the tests that exist still pass before a
  land (section 8).

Of the assistant (proposed; approved with the plan):

- **P1. The requirement R36:** "Progress on the console. The console shows what a build does:
  its stages in plain words, and one line that changes each second. No stage is silent."
- **P2. A child reports during a step** with one more kind of line on its standard output:
  the stage, the count done, the total, and a name. One child prints at most 5 of them each
  second. The lines go to the log as today. Changed at step 2: a loop reports after a fixed
  count of its work, and not after a time.
- **P3. The process of `executable_build` draws.** It reads the output of a child through a
  pipe, copies each line to the log, and holds the last report. A timer draws the line again
  each second, so the clock moves when no report comes. Changed at step 2: the build process
  reads the log file of the child, and no pipe.
- **P4. The clock of a stage stands beside the time of the same stage in the last build of
  the same way,** from the record of the builds. With no such build, the line shows the clock
  alone. The plan computes no time that is left.
- **P5. Two forms of the output.** On a terminal the line changes in place. On another output
  (a file, a pipe, CI) each stage prints one line at its start and one at its end, and one
  line each 30 seconds between them. Changed at step 4: the first line of a stage comes
  after 1 second, and a stage of less than 0.05 s prints no line.
- **P6. The details leave the console.** The lists of the bundle and the description of the
  binary go to the file `build.log` of the build state. The last line of a build names the
  file.
- **P7. A warning or an error prints on a line of its own,** above the line that moves. The
  text of a failure stays as it is today.
- **P8. The cost is read from the record of the builds** (R35, D3): the builds of step 6
  write the time of each stage, as each build does, and the plan compares them with the
  record of the same builds of before. No run is made for the cost alone.

## 6. The steps

- [x] **1. The requirement** (P1): R36 in `documentation/requirement/requirements.md`, with
  its measure in section 5 and its trade-off against R3 and R4 in section 4.
  - Done 2026-12-07. R36 is in group 2.8, after R30. Section 4.1 says that R30 serves R36: the
    record of the builds gives the last time of a stage.
  - The owner set no tier for R36. Section 6 of the requirements holds it as an open question,
    with the proposal of the assistant: tier 2, beside R30.
- [x] **2. The report line and the process that draws** (P2, P3, P5): the code that reads a
  report line, holds the state of the stages, and draws the two forms. `executable_run` reads
  the child through a pipe. A few unit tests: a report line is read, and each of the two
  forms is drawn into a buffer.
  - Done 2026-12-07: `src/progress.jl`, and `executable_run` takes the progress of a build.
  - **P3 changed: the build process reads the log file of the child, and no pipe.** A child
    writes its output into its log file itself. The build process reads the new lines of
    that file each 0.2 s, on the timer that draws. The reasons, read in the code:
    1. A child keeps the standard output that it has today, a file with plain writes. With
       a pipe, each print of a child becomes a write through the event loop of Julia, in
       processes that fork and that write an image.
    2. The log of a child does not pass through the build process. A child whose build
       process stops ends its work and keeps its log, as today.
    3. A copy of a child (the trial of an apply, the results of an image) sends its output
       to a file of its own, so a pipe gets no report from it.
  - **P2 changed: a loop reports after a fixed count of its work,** and not at most 5 times
    each second. Two builds of the same sources then write the same lines, and nothing in
    a child depends on the time (R17).
  - **A limit:** the timer runs in the build process. While that process computes with no
    wait, the line does not change. That is the bundle step, 1.5 s for projectured. Each
    other long stage is a child process, and the build process waits for it.
  - The unit tests: one test set, "the progress of a build": a report line, the text of a
    time and of a count, each of the two forms into a buffer, the read of a log, and the
    times of the last build from the record. The unit tests of the package pass with it:
    470 of 470 checks, 2 min 3 s.
- [x] **3. The stages report** (P2, P4): the load by packages, the compile by roots, the
  results process by its list where the code has the count, the process of a file of changes
  by its steps, and the stages of the parent process. The first line with the way, the reason
  and the last time.
  - Done 2026-12-07. A stage has the name of its step in the record of the builds, so the
    time of the last build of the same way comes from that record with no new field (P4).
  - **What each stage shows:** the package files and the load, a count of packages with the
    name of the package. The compile, a count of the roots of the image, one report for
    each 64 roots. The write of the image, a clock (D2). The process of a file of changes,
    the name of its step: apply the edit, compile the code again, select the code, write
    the file. The results process, the name of its part and a clock.
  - **The results process has no count.** Its loop runs in a copy of the process, and the
    output of that copy goes to a file of its own. A count needs a second file that the
    build process reads. Not done: the stage took 81 s of the 738 s of the first build of
    projectured, and it shows a clock beside its last time.
  - **The first line** names the way, the reason of a slower way and the time of the last
    build of that way. When a file of changes can not carry the edit, one more line says
    why, and names the way that the build takes then.
  - **The last line changed:** `Built <folder> in <time>: <way>.`, in place of
    `CompilerServer: the executable in <folder>: <way>, <seconds> s; <reason>`. The reason
    is in the first line and in the record of the builds. The gate of the project run and
    `bench/build_memory.jl` read the new line.
  - **The check:** the unit tests, and the gate of the executable build, which makes 20
    builds of the small test project in each way. It passes: each build takes the expected
    way, and each executable gives the output of its sources (8 min 6 s for the job, 5.0
    GiB at its peak). The console of its first build, on an output that is no terminal:

    ```
    Building GenApp: the first build.
      Bundle the libraries ...
      Bundle the libraries             4.7 s
      Load the sources ...
      Load the sources                 6.6 s
      Run the workload ...
      Run the workload                 0.0 s
      Compile the program ...
      Compile the program        31,744 of 91,358 functions, 30 s
      Compile the program        41,472 of 91,358 functions, 1 min
      Compile the program         1 min 19 s
      Write the image ...
      Write the image                  7.6 s
      Link the image ...
      Link the image                   0.6 s
      Prepare the next builds ...
      Prepare the next builds          2.4 s
    Built /var/tmp/.../app in 1 min 41 s: the first build.
    ```

    And of a build after an edit:

    ```
    Building GenApp: a file of changes. The last one took 2.2 s.
      Compile the changes ...
      Compile the changes              2.2 s
    Built /var/tmp/.../app in 2.2 s: a file of changes.
    ```
- [x] **4. The details in a file** (P6, P7): the lists of the bundle go to `build.log`, and
  the last line of a build names it.
  - Done 2026-12-07. The file `build.log` of the build state gets each line that stays on
    the console, with the date of the build, the lists of the bundle, and the log file of
    each child process. A first build starts the file, and each other build adds to it.
  - **The line `Details: <file>` ends a build that wrote an image:** the first build and
    the whole image. A build of a file of changes prints no such line, as the sketch of
    section 2 shows it with three lines.
  - **P7:** a warning of the build process prints above the line that moves: the statements
    that compiled no code, and the results that are not written. A line that Pkg or the
    linker prints by itself does not go through the progress code, and the line that moves
    is drawn again after it.
  - **Three corrections after the first run of the gate.** The count of the compile is the
    count of the first pass: the second pass takes its marks from the first, and the first
    one took at least 9 of 10 parts of the stage in the gate. A stage of less than 0.05 s
    prints no line: the gate showed `Run the workload 0.0 s`. On an output that is no
    terminal, the first line of a stage comes after 1 second, so a short stage prints one
    line and not two (P5).
  - **The check:** the unit tests, 471 of 471 checks. The gate of the executable build
    passes again: 20 builds, 8 min 6 s for the job, 4.9 GiB at its peak.
- [x] **5. The builder of projectured-julia** (P6): the description of the binary and the
  explanation of the ways leave the console. The work is in a worktree of projectured-julia,
  and its check is `test_builder`. The omnet IDE gets the change with no work.
  - Done 2026-12-07, on the branch `build-progress` of projectured-julia (`42338f5cf`).
  - **The explanation of the ways** is one line now: "this build compiles with
    CompilerServer.jl; --help says what such a build gives". The help text of the build
    command of projectured and of the omnet IDE holds the explanation already. The function
    `describe_compiler_server_build` stays: it is an export.
  - **The description of the binary** is one line for a build that compiles: it names the
    written package and `<name> --build-info`, with which the binary prints the description.
    A call that only writes the package (`compile = false`) prints the description as
    before. The description does not go to `build.log` (P6 said so): the binary and the
    written package hold it, and the builder knows it before the compiler server starts
    the file.
  - The line "Building <program> with CompilerServer.jl" is gone: the first line of the
    compiler server says it.
  - **The check:** `test_builder`, 4 parts, 653 pass, 0 fail, 0 error, 2 broken (marked).
- [x] **6. The look** (P8): one first build and one build after an edit of projectured, and
  one build after an edit of the omnet IDE. The record holds the text of each console, the
  longest time with no change of the console, and the times of the stages beside those of
  the same builds of before.
  - Done 2026-12-07. Four builds, each in a terminal that `script` recorded with the time
    of each output: the first build and a build after an edit, of projectured and of the
    omnet IDE. Each ran in a worktree with the two branches of this plan, on 16 cores,
    with no other job on the machine, and each ended with exit code 0. The new build
    state got the record of the builds of the main checkout, so the lines show the times
    of the last real builds.
  - **The first build of projectured.** The compiler server puts 10 lines on the console:

    ```
    Building ProjecturedApp: the first build. The last one took 12 min 18 s.
      Bundle the libraries             4.2 s
      Compile the dependencies          30 s
      Load the sources                  32 s
      Compile the program         5 min 55 s
      Write the image                   40 s
      Link the image                   1.8 s
      Prepare the next builds           46 s
    Built build/projectured in 8 min 28 s: the first build.
    Details: build/projectured.build/build.log
    ```

    While a stage runs, its line changes in place, for example:

    ```
      Compile the dependencies   30 of 92 packages, 24 s (the last time: 7.7 s): Libglvnd_jll
      Load the sources           21 of 46 packages, 25 s (the last time: 27 s): ProjecturedMath
      Compile the program        25,280 of 87,527 functions, 18 s (the last time: 9 min 4 s)
      Write the image            39 s (the last time: 1 min 9 s)
      Prepare the next builds    evaluate the expressions, 37 s (the last time: 1 min 21 s)
    ```

    The count of the compile does not move at one speed: it passed 39,000 of the 87,527
    functions in the first 45 s of the 5 min 55 s.

  - **The build after an edit of projectured** (a new body of one function), 3 lines:

    ```
    Building ProjecturedApp: a file of changes. The last one took 6.8 s.
      Compile the changes              6.3 s
    Built build/projectured in 6.5 s: a file of changes.
    ```

    The line that moves names the step of the process: `apply the edit, 4 s (the last
    time: 6.7 s)`, then `compile the code again`, `select the code`, `write the file`.
  - **The omnet IDE** shows the same lines, with no work in omnet-julia. Its first build:
    11 min 2 s, 10 lines. Its build after an edit of one method: a file of changes in 28
    s, 3 lines, and the line that moves showed `apply the edit` for 25 of them.
  - **The longest time with no change of the console (the measure of R36):**

    | build | inside the build | in the whole command |
    |---|---|---|
    | projectured, the first build | 1.2 s | 2.3 s |
    | projectured, after an edit | 1.0 s | 1.5 s |
    | the omnet IDE, the first build | 2.5 s | 4.6 s |
    | the omnet IDE, after an edit | 1.0 s | 1.2 s |

    Before this plan: about 12 minutes in a first build of projectured. The 2.5 s is the
    copy of the linked image to its place, which the build process does with no wait
    (the limit of step 2). The longest time of each whole command is at its start, before
    the compiler server works: the builder loads and resolves the project.
  - **The times of the stages, in seconds, beside the same builds of before** (P8). The
    builds of before are those of the record of the main checkouts, of 2026-12-07.

    | stage | projectured, now | before | the omnet IDE, now | before |
    |---|---|---|---|---|
    | the whole build | 508.4 | 738.3 | 662.2 | 674.1 |
    | the app folder | 3.9 | 1.5 | 3.8 | 2.2 |
    | the package files | 29.7 | 7.7 | 58.8 | 0.1 |
    | the load | 27.5 | 27.0 | 32.7 | 30.2 |
    | the compile | 354.6 | 543.9 | 453.9 | 524.9 |
    | the save | 39.6 | 69.3 | 51.8 | 54.0 |
    | the link | 1.5 | 2.7 | 2.0 | 2.0 |
    | the results process | 46.4 | 81.3 | 52.5 | 54.8 |

    The build after an edit of projectured: 6.49 s now, 6.8 s before. The build after an
    edit of the omnet IDE has no pair: its edit is another one than that of the record.
  - **What the comparison says:** no stage that reports is slower than before. It does not
    measure the cost of the progress: the builds of before ran under conditions that the
    record does not hold (the cores, the other jobs), and the package files compiled again
    here, because the depot of a worktree did not hold them. No run was made for the cost
    alone (D3).
  - **The whole command prints more than the compiler server.** The builder of
    projectured-julia adds its own lines before and after: 37 lines in all for the first
    build of projectured, against about 155 before, and 28 lines for the build after an
    edit. They are the resolve of the project by Pkg and the notes of the bundle (the
    fonts, the assets, the size, the start). This plan did not change them.
  - The requirement R36 holds the measure now (section 2.8 and section 5 of the
    requirements).

## 7. What this plan does not do

- It changes nothing in our Julia. The stage that writes the image shows a clock.
- It shows no progress for a compile that Julia does by itself: the package list of a start
  from source or of a test.
- It does not change what a build compiles, and it does not change the records of R30.

## 8. How the work runs

- The steps 1 to 4 and 6 are in a worktree of CompilerServer.jl, one commit for each step.
  Step 5 is in a worktree of projectured-julia.
- Each Julia run is a job of `workspace/bin/bounded-run`.
- The unit tests of the compiler server and its gate of the executable build pass before a
  land. They exist today, and step 2 changes how a build reads each child process.
- A land and a push need the word of the owner.

## 9. The answers of the owner

2026-12-07, to "what do you suggest?" and to the sketch of the compact form: "I would like to
see a line that moves but there should not be a large silence, e.g. 27 seconds for loading the
sources, if progress is possible it would be great". To the question "For the stage that
writes the image, is a clock against the time of the last build enough?": "yes, the clock is
enough, write the short plan".

2026-12-07, to the question "Do you approve the plan with its proposed decisions, and do I land
its commit on main of CompilerServer.jl and push it?": "yes, approved, land and push, don't
overtest it, it's just logging".
