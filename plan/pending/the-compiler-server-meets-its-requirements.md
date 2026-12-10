# The compiler server meets its requirements

> **Status (2026-12-07): agreed by the owner on 2026-12-06; the first goal is reached.** The
> assistant drafted it; the owner answered its questions and agreed the order of section 4 on
> 2026-12-06. On 2026-12-07 the builds switched, and the assistant brought the facts of the
> sections 1, 3, 4 and 6 to that state. The owner agreed the next first goal on the same day:
> a test starts from the image of the compiler server (section 4). An overview:
> for each mechanism of the package, the requirements that it serves, what exists, what comes
> next, and where it goes in the long term. It has no steps of work: each item of section 4
> gets a plan of its own when its turn comes. On 2026-12-10 the assistant added the sections
> 3.13 and 3.14, after the owner asked for the design of sources whose top level only
> declares; their "Next" lines are proposals.

## 1. The frame

- **The requirements** are `documentation/requirement/requirements.md`: R1 to R35, the rule R20, the first
  goal and the tiers of its section 3. A number "R…" in this plan is a requirement there.
- **The first goal** was the switch of the builds of projectured and of the omnet IDE from the
  merged branch to this package. It is reached (2026-12-07). Its plan is
  `plan/done/projectured-and-the-omnet-ide-build-with-the-compiler-server.md` in
  projectured-julia, and "the plan of the switch" below is that plan. Its step 18 holds the
  measures of the two systems, and its section 11 names what it left open.
- **The long-term design** is section 12 of
  `plan/pending/an-agent-gets-a-cheap-cycle-and-a-user-gets-a-fast-application.md` in
  projectured-julia: twelve decisions of the owner of 2026-12-01 ("the system"). It has no plan
  yet. Each mechanism below names the decision that it grows into, and section 5 names where the
  package of today differs from it.
- **The sources of projectured and of omnet get a rule** (the owner asked for its design on
  2026-12-10): the top level of a source file only declares, and the program has no global
  state. The plans are `plan/pending/the-top-level-of-the-sources-only-declares.md` in
  projectured-julia and in omnet-julia. Sections 3.13 and 3.14 say what the rule and the given
  base mean for this package.
- The sections (§) are those of `documentation/design/architecture.md`, unless a line names another document.

## 2. The parts of the system

| part | what it is |
|---|---|
| our Julia | stock Julia 1.14 with a short series of new entries and hooks (`documentation/design/julia-changes.md`) |
| the store | the parts (the machine code of one function, with its record) and the manifests of the products |
| the loaded program | a process that holds the program of one version of the sources and applies each edit |
| the products | the image of a first build with a small file of changes; a whole image; package files; a process that starts with the image |
| the command | `executable_build` and the verb `run`; for the switch, the builder of projectured calls them |
| the checks and the measures | the unit tests, the gates, the runs of `bench/` and their records |

## 3. The mechanisms

### 3.1 Our Julia: a short series of hooks

- **Serves:** R1, R2, R22, R23; a part of R17 and R32.
- **Today:** the branch `compiler-server-1.14` of `levy/julia`: 37 commits on `v1.14.0-beta2`,
  2,394 lines added, built and run on Linux x86-64 only. The builds of projectured and of the
  omnet IDE use it. Two more branches hold the series on the master of upstream. Two changes
  have a pull request upstream (#63150, open); the others are not sent.
- **Next:** the forms that the review asked for (the hook of change 4, the open points of
  `documentation/design/julia-changes.md`); the moves along `release-1.14`; the move to 1.15 in a later plan.
- **Long term:** decisions 8 and 12. A hook is off by default, so with each hook off the build
  is stock Julia.

### 3.2 The store of parts

- **Serves:** R7, R8, R9, R12, R13, R24, R25, R34; R20 through the record.
- **Today:** a part has a name from its method, the hash of its source and its types, and a
  version from the hash of its record. One name can have many versions, so the store holds the
  results of many versions of a program. The writers of package files of all worktrees share
  one store. Each file is written whole by a rename; `apart_clean_store` removes a part that no
  manifest names after a grace time. The one command keeps a store for each app folder, so its
  builds share nothing between worktrees (the gap of R8).
- **Next:**
  - one store for each machine for the one command too (R8, R34);
  - names that do not come from the history of a process: the names of closures (§11.5)
    (R9, R6). The long-term design points to a name from the place of the definition
    (decision 4, rule 2). The plan of this item chooses the way (the owner, 2026-12-06);
  - a cheaper check of the records: 38 s for 127,000 parts on projectured (§11.3) (R3);
  - the check of the identity of the code at the install (`documentation/design/compile-apart.md`, question 4)
    (R20);
  - a measure of the size of the store (R12).
- **Long term:** decision 7: values and answers by the hash of their content, one store for
  each machine, a value leaves by a size limit with pins, a stored value is mapped and not
  copied, each answer can be checked, and two machines can copy values (R24).

### 3.3 The loaded program and the apply

- **Serves:** R3, R6, R20, R21, R28; the base of R14.
- **Today:** the apply finds the changed top-level forms, evaluates them, and Julia ends the
  typed code of the cone. The trial checks an edit in a copy of the process made by a fork
  (Linux, one thread). The rule of the reach and the record of use (change 26) keep the trial
  to the forms that an edit can reach. An edit that the apply can not take is refused, and the
  build takes a slower way. The 57 edit cases and the replay compare the program with a fresh
  load.
- **Next:** the trial on large programs: 20.5 s of the 25.1 s of an export edit on projectured
  (R3); one server for each worktree, or one for several, against the memory of R4; a way
  without the fork on macOS and Windows (R32).
- **Long term:** decisions 6 and 11: one loaded program for each worktree in use, a change
  makes a new loaded program from a copy of the nearest one, and one system process for each
  machine serves each agent and the user.

### 3.4 The image and the small file: the one command

- **Serves:** R3, R20, R21, R26, R29; R4 and R5 in the first build.
- **Today:** `executable_build` takes the fastest way that carries an edit, and it writes the
  way and the reason into `builds.txt`:

  | way | time |
  |---|---|
  | a small file of changes beside the image of the first build | 0.3 to 1.4 s on the small test project; 7.8 to 9.1 s on projectured |
  | an exported name that comes, with the check of the written pages | 26.3 s on projectured; 27.4 s when a body edit is in the changes |
  | an exported name that leaves, with the replay of the shown names | 19.3 to 19.4 s on projectured; 36.5 s when a body edit is in the changes |
  | the whole image, from the image of before | 113.7 s for a new global variable and 90.0 s for a new module on projectured |
  | the first build | 513 to 525 s on projectured, 725.9 s on the omnet IDE |
  | a build with no change | 2.9 s on projectured |

  The times of projectured and of the omnet IDE are the wall time of the build command through
  the builder of projectured-julia, in a job with 8 cores (step 18 of the plan of the switch).
  The memory of the job of a first build is 8.12 GiB for projectured and 9.43 GiB for the omnet
  IDE. An edit of a body needs 1.62 GiB, and a whole image 4.39 to 4.67 GiB.

- **Next:** the floor of the whole image, which is the check of the records (38 s) and the
  write of the image (29 s) (R3). The switch accepted that a new global variable and a new
  module give the whole image (D10 of the plan of the switch).
- **Long term:** decision 8, rule 4: a change writes no package file and no image. A definition
  is stored as its lowered form, and a bundle (an image) is written whole in the background,
  never on the path of an edit. The small file stays as an option, for a load of stock Julia
  that needs it for speed (the owner, 2026-12-06; section 5).

### 3.5 A process that starts with the image

- **Serves:** R3 for tests, scripts and agents; R26, R16, R29.
- **Today:** the verb `run` builds the image of a project for the sources of now and starts
  Julia with it (§11.7). The small files have a folder for each identity of an image, with a
  link to the small file of now. A package that the image does not hold loads from its
  sources. One build at a time holds a store.
- **Next:** a small file in a plain process of projectured; the code of the tests in the image;
  a measure of the memory that processes share (R16); the measure of code coverage (R33). The
  owner decided that the tests of projectured and of the omnet IDE run on our Julia, and that
  the merged branch retires from them (D25 of the plan of the switch). That move is done
  since 2026-12-08: its plan is
  `plan/done/the-tests-run-on-the-julia-of-the-compiler-server.md` in projectured-julia.
- **Long term:** decision 6, rule 3: a process is a copy of the loaded program of its worktree
  (32 to 33 ms on projectured, one thread), or a bundle.

### 3.6 Package files with parts

- **Serves:** R11, R8, R34, R2, R33.
- **Today:** the writer of stock Julia takes the machine code of each function from a part. The
  build id of a file comes from its content, so a package whose bytes did not change keeps the
  packages above it valid. A new worktree of a built commit compiles no function. A link of
  package files (`src/link.jl`) is a prototype that no build uses.
- **Next:** none for the switch. Later: the package binary for delivery, a writer with no
  inference (from the records), and the cascade by a link.
- **Long term:** decision 8, rule 4b: a package binary is a bundle.

### 3.7 Code from the store in a running process

- **Serves:** R14, R15, R9, R27; R10 for the code of a first call.
- **Today:** `jl_install_objects` (change 3) links parts into a running process with no LLVM. No
  product uses it. Change 27 makes a throw fast through code that the JIT linked object by
  object.
- **Next:** the design of R14: a process asks for the edits it wants, takes an edit whole or
  not at all, and keeps the full or the weaker promise. The apply of 3.3 and the install of
  parts are its two halves. Then the code of a first call from the store (R15).
- **Long term:** decision 5, rules 4 and 5 (a process asks at the first call, and one compiler
  serves each process), decision 6, rule 5 (a process follows a change only when it asks), and
  the proof P4 of that plan.

### 3.8 The executable with no compiler

- **Serves:** R10, R26.
- **Today:** nothing. Stock Julia has the option `--trim`.
- **Next:** not designed. Its build compiles each call ahead, or the program asks a process of
  the system for the code of a call at its first call (R10, the owner, 2026-12-06), with the
  install of 3.7.

### 3.9 Determinism and the reference modes

- **Serves:** R17, R18, R19, R20.
- **Today:** the option `--deterministic-object-ids` and the sort of the work list (changes 12
  and 13). Two rebuilds differ in 50 bytes, as two stock builds do. The groups of the driver
  give the order of the work to the image, so two images of a first build differ. Gates compare
  bytes: the link of package files, and a file of changes against a whole build.
- **Next:** a deterministic mode of the one command, with an order from a key and not from the
  work (R17); stock that is itself deterministic, and then a mode equal to stock (R18).
- **Long term:** decision 7, rule 6: each answer is computed again with no reuse and compared.

### 3.10 Memory and cores

- **Serves:** R4, R5, R34, R3.
- **Today:** a first build infers the program one time, a build that ends after the save writes
  the image with no fork, the driver and the provider work in groups, and the build sets no
  heap limit (D13 of the plan of the switch). The linker of Julia needs 0.99 GiB where GNU ld
  needed 9.25 GiB. The save of the image now holds the peak of the job: 9.35 to 9.50 GiB on the
  omnet IDE. LLVM runs on many threads (change 2); the trial in a fork runs on one.
- **Next:** the memory of the save (D15 left it out of the switch); the size of a group; a
  measure of the processor time of all builds of a machine (R34).
- **Long term:** decision 11, rule 5: each loaded program and each run has a limit of memory
  and of cores in one budget of the machine.

### 3.11 Safety, many at the same time, and reports

- **Serves:** R28, R29, R30, R21.
- **Today:** the trial in a copy; the files of the store and the small files are put in place by
  a rename; one build at a time for a store, by a lock; `builds.txt`, the memory log, and the
  counts of the manifests.
- **Next:** a test that kills a process at each step and checks the server and the store
  (R28); many builds at the same time on one shared store (R29 with R8); the report of why each
  function compiled again (R30).
- **Long term:** decision 11, rule 2: the system process is the only writer of the store.

### 3.12 Platforms, tools and other machines

- **Serves:** R31, R32, R33, R24.
- **Today:** Linux x86-64. A stack trace of an executable with parts equals that of stock. The
  measures on projectured and on the omnet IDE are made by hand.
- **Next:** after the switch: our Julia on macOS, Windows and the other processors of Julia,
  with slower ways where the fork and the soft-dirty bits are missing (R32); code coverage,
  debuggers and profilers with parts (R33); values between machines after R17 (R24).

### 3.13 Sources whose top level only declares

- **Serves:** R3 and R6 for the sources of projectured and of omnet; R4 and R5 through the
  trial that such an edit does not need; R35.
- **The idea.** A top-level form that declares changes one known thing: a method, a type, a
  constant. A form that runs code can change each object of the program, so the package
  evaluates it again after an edit that reaches it, and then checks what it wrote, or writes
  the whole image (§11.6). The plans of the sources remove these forms: no loop that exports
  names, no call that fills a table at a load, no `__init__` function that fills a table. A
  table that parts fill becomes a function with a method for each part (the owner,
  2026-12-10: "way 2, a method for each part"), which is the declared table of rule 3 of
  decision 3.
- **The package stays general.** It carries each edit of each Julia source, as R20 and R21 ask.
  The slower ways stay: the check of the written pages, the replay of the shown names, and the
  whole image from the image of before. The rule is a property of the sources of the owner. It
  makes the fast way the one that their edits take.
- **Today** (counted on 2026-12-10 by the parser of Julia, with the kinds of
  `SourceDiff.entry_kind`): projectured has 26,557 top-level forms, and 578 are of a form that
  the apply classes as "other"; omnet has 13,568, and 305. Of these, 96 loops of projectured
  and 7 loops and 33 calls of omnet pass names from one module to another: they are the
  export edits of §11.6, which 36 % of 400 commits of projectured make. A build of projectured
  takes 26.3 s for an exported name that comes, 19.3 to 19.4 s for one that leaves, and 90.0 to
  113.7 s for the whole image (3.4).
- **Next** (proposed by the assistant):
  - a measure before and after the plans of the sources: the way and the time that each edit
    of a history of real commits takes, from `builds.txt` (R35). The goal of the measure: after
    the plans, no edit of the sources of the owner takes a way slower than the small file;
  - the build names each top-level form that the apply classes as "other", with its file and
    its line, so that the guard of the sources and the package can not differ in silence (R30);
  - open: the test project has the shape of the real code of today, with a loop that exports
    names (§13.4). Whether it gets a second shape that follows the rule is not decided.
- **What the rule does not change:** the names of closures (3.2), an edit of a type or of a
  macro, which reaches each user of it, and the time of the small file on a large program
  (7.8 to 9.1 s on projectured).
- **Long term:** decision 3. Rule 2 (a form that changes an object also reads it) stays the
  base for each Julia source. With the plans of the sources, the code of the owner uses only
  rule 3, so no chain of such forms runs again after an edit.

### 3.14 The given base: the outside packages

- **Serves:** R3 for a first build, R6, R7, R8, R12.
- **The decision** is decision 9 of the long-term design: the system tracks each package whose
  source is in a worktree, and each other package, the standard libraries and Julia are the
  given base. The owner, 2026-12-10: "we can assume the base image contains all external
  dependencies which are not developed as part of projectured or omnet. We don't have to
  support following the changes in these packages and can simply rely on the base image."
- **Today:** the package has no base of the outside packages. The base image of
  `documentation/design/architecture.md` is the system image of Julia: `Base` and the standard
  libraries. A first build loads and compiles each package of the manifest into one image, and
  the store gives the parts that an earlier build made. The apply follows only the files of
  the tracked packages.
- **Measured** (2026-12-10, by a walk of the method tables in a process that starts from the
  image of the omnet IDE of 2026-12-09; 164 loaded packages, 39 of them of projectured or of
  omnet): the image holds 188,941 compiled functions. 66,538 (35.2 %) are methods of the
  packages of the owner. 29,802 (15.8 %) are methods of an outside package with a type of the
  owner in their argument types. 92,601 (49.0 %) are methods of an outside package with no type
  of the owner: 73,859 of them are of `Base`, `Core` and `Compiler`, and about 18,700 are of
  the other outside packages. A first build of that IDE compiles about 110,000 functions.
- **Next** (proposed by the assistant): a base image for one manifest, which a first build of
  each worktree starts from. A measure comes first (R35): the time and the memory that a first
  build spends on the about 18,700 functions of the outside packages, and the time that the
  check of the records spends on them.
- **The limit:** rule 3 of decision 9. An outside method that is compiled for a type of the
  owner follows the edits of the owner. So the 29,802 functions of that group stay outside
  the base.
- **Long term:** decision 9, rule 2: one name stands for the whole base, the build of Julia and
  the list of the package versions. A change of that list makes a new base, and it takes the
  slow way.

## 4. The order

1. **The first goal: the switch.** Done on 2026-12-07: each step of the plan in
   projectured-julia is landed, and the builder holds no code for the merged branch.
2. **Tier 1, after the switch.** The time from an edit to a result on large programs: the trial
   and the floor of the whole image (R3). The memory of the save (R4, R5). The forms of the
   Julia changes for upstream and the moves of the base (R1, R22, R23). Names that do not come
   from the history of a process, so that only the cone compiles again (R6).
3. **Tier 2.** One shared store for the one command (R7, R8, R9, R34). The test of a crash, and
   the reports (R28, R30). The deterministic mode and the mode equal to stock (R17, R18). The
   start with Julia 1.15 (R26). The run speed (R27).
4. **Tier 3.** The package binary for delivery (R11). The disk (R12, R13). A process that
   follows edits, and the first call from the store (R14, R15). The memory that processes
   share (R16). Values between machines (R24). The tools (R33). The other platforms (R32). The
   executable with no compiler (R10).

Where the long-term design joins: its plan comes on the word of the owner. Each item of tier 2
and tier 3 is planned so that it moves toward that design and not away from it.

**The next first goal** (the owner, 2026-12-07): a test starts from the image of the compiler
server. It is the item "the code of the tests in the image" of 3.5, and it comes before the
tiers, as the switch did. Its first step is the move of the tests to our Julia (D25 of the plan
of the switch), which has its plan in projectured-julia. The goal itself has no plan yet.

Three pieces of work wait beside this order, and the owner did not place them:

- **The rule of the sources** (3.13). Its plans are in projectured-julia and in omnet-julia.
  The assistant proposes its measure before the trial and the floor of the whole image of
  tier 1: when the sources of the owner follow the rule, their edits do not take those two
  ways.
- **The given base** (3.14), with its measure first.
- **The probes of the shared compile** (`the-probes-show-whether-the-shared-compile-holds.md`).
  The owner set their start after the switch. Their round 1 needs no change of Julia. The
  assistant proposed them after the goal of the tests, and the memory of the first build after
  them.

## 5. Where the package and the long-term design differ

| | the package today | the long-term design | the answer, or the question |
|---|---|---|---|
| a change | writes a small package file beside the image | writes no package file and no image: lowered forms and machine code (decision 8, rule 4) | The small file stays as an option. The owner, 2026-12-06: "the small file can stay as an option if stock loading performance needs it. Our own lower may not need it" |
| the writer of the store | each writer process | the system process alone (decision 11, rule 2) | |
| the store | one for each app folder for the one command | one for each machine (decision 7, rule 2) | |
| a process with no compiler | can not compile at the first call | asks the system for the machine code at the first call (decision 5, rules 4 and 5; proof P4) | Allowed: R10 says so now (the owner, 2026-12-06: "This could be allowed") |
| the names of closures | from the history of the process | from the slot of the form and a number inside it (decision 4, rule 2) | §11.5 has three ways. The design points to a name from the place of the definition. The plan of this item chooses the way (the owner, 2026-12-06) |

## 6. Coverage: each requirement and its mechanisms

State: **built**, **in part** (built for some cases), **designed** (a design, not built), or
**open** (no design).

| requirement | mechanisms | state |
|---|---|---|
| R1 few changes of Julia | 3.1 | built: 37 commits, 2,394 lines |
| R2 the compiler of stock Julia | 3.1, 3.6 | built |
| R3 short wall time | 3.3, 3.4, 3.10 | in part: a small edit in seconds; the trial on large programs and the whole image are slow |
| R4 little memory | 3.10, 3.3 | in part: 9.43 GiB for the first build of the omnet IDE; the server between builds is not measured |
| R5 busy cores | 3.10 | in part: the trial in a fork has one thread |
| R6 incremental | 3.3, 3.2 | in part: the names of closures |
| R7 reuse across edits | 3.2 | built |
| R8 sharing between versions | 3.2 | in part: the package files; open for the one command |
| R9 no computation twice | 3.2, 3.7 | in part: the names of closures, and the writers infer again |
| R10 small executables | 3.8, 3.4 | open |
| R11 small package files | 3.6 | in part: the parts; no package binary for delivery |
| R12 little disk space | 3.2 | open: no measure |
| R13 little disk access | 3.2 | open: no measure |
| R14 new code in a running process | 3.7, 3.3 | open: the spectrum is set, the mechanism is not designed |
| R15 compile at the first call | 3.7 | built by the JIT of stock Julia; from the store: open |
| R16 shared code memory | 3.5 | open: not measured |
| R17 deterministic builds | 3.9 | in part: two rebuilds differ in 50 bytes; a first build follows the order of the work |
| R18 builds equal to stock | 3.9 | open |
| R19 free builds | 3.9 | allowed |
| R20 correct products | 3.3, 3.9, 3.2 | built: the trial, the checks, the gates, the compare with a fresh load; a gap: the identity of the code at the install |
| R21 no refusal | 3.4 | built |
| R22 changes that upstream takes | 3.1 | in part: one pull request (#63150) is open |
| R23 new versions of Julia | 3.1 | built for 1.14 |
| R24 sharing between machines | 3.2, 3.12 | open |
| R25 a store with a bound | 3.2 | built: the cleanup with a grace time |
| R26 a fast start | 3.4, 3.1 | in part: 313 ms for projectured, which the owner accepted for the switch (D17); the target waits for the image format of upstream (#64840), Julia 1.15 |
| R27 fast code | 3.7, 3.10 | in part: measured in the steps 15 and 16 of the plan of the switch. The drive of projectured and of the omnet IDE is not slower than with the merged branch. The program compiles 310 statements against 296, and 164 against 116 |
| R28 a fault damages nothing | 3.11, 3.3 | in part: no test of a crash |
| R29 many at the same time | 3.11, 3.5 | built for one build at a time for a store |
| R30 reports | 3.11 | in part |
| R31 large programs | each | measured by hand on projectured and on the omnet IDE |
| R32 platforms | 3.12, 3.1 | in part: Linux x86-64 |
| R33 the tools of Julia | 3.12, 3.5 | in part: stack traces; coverage open |
| R34 little processor time in all | 3.2, 3.10 | in part: not measured as a run |
| R35 a decision is measured | each | in part: the probes of §11.6 and §11.7; each design document has a table of its decisions |
