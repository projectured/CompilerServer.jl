# The probes show whether the shared compile holds

> **Status (2026-12-07): a draft of the assistant; the owner answered its four open points
> (section 7). Nothing of the design is decided. The switch is done, so the condition of the
> start holds (answer 1 of section 7). No probe ran, and the start of step 0 needs the word of
> the owner.** The owner asked for the plan on 2026-12-06: "Now can we create a plan to probe various
> parts of the design if this is the right direction or if we would need to change the design?
> I mean not implement the design in full but try the different cases and measure what the
> requirements want. This is to mitigate risk to be on the wrong track."

## 1. The frame

- **The design** is `documentation/design/shared-compile.md`: one store for each machine with
  the results of inference and the code in packs, a process for each source tree, and one code
  process that does LLVM and writes the store, or claims in files in place of that process
  (its section 16). Its decisions are S1 to S7 (its section 12).
- **The rule** is R35 of `documentation/requirement/requirements.md`: a decision holds when a
  probe measures that it gives what its requirements want. A number "R…" in this plan is a
  requirement there.
- **A probe** tries one claim of the design with the least code that can measure it, and gives
  the measures of section 5 of the requirements, against the way of today and against stock.
  A probe is not the implementation. Its scripts stay in `documentation/study/<probe>/`. A
  change of Julia for a probe stays on a local branch of our Julia: the fork stays minimal (D3
  of the plan of the switch), and no product uses the change.
- **The owner judges each result.** The numbers of the requirements are directions, not limits
  (section 1 of the requirements), so this plan fixes no number that makes a claim hold or
  fail. After each round of section 5, the owner decides for each claim: it holds, the design
  changes, or the design is set aside.
- **The first goal came first.** The probes start after the switch of projectured and of the
  omnet IDE. The switch is done (2026-12-07; the plan is in `plan/done/` of projectured-julia).
  The probes run on the machine of the measures of §11.3 of
  `documentation/design/architecture.md`, where the Julia of the package is built (section 7).
- **The Julia of the probes** is the branch `compiler-server-1.14` of `levy/julia` (37 commits
  on `v1.14.0-beta2`), which the builds use since the switch.

### 1.1 What is known already

The long-term design measured parts of this shape (section 12 of
`plan/pending/an-agent-gets-a-cheap-cycle-and-a-user-gets-a-fast-application.md` in
projectured-julia). The probes build on these results and do not repeat them:

- **P4 (its section 12.21): code from the store at the first call.** A process that has the
  definitions and no machine code runs the workload of the test project with machine code
  from the store, and compiles no function of the workload. The question at the first call
  needs no change of Julia: `jl_set_typeinf_func` sets the function that the runtime calls
  when a method instance has no code. A piece costs 0.22 ms when a process installs all at the
  start, and 0.49 ms at a first call, against 1.35 ms for a compile. A stack trace lost the
  frames of the code from pieces. The script is `documentation/study/probe/first_call.jl`.
- **P1: a copy by `fork` of a loaded program** runs a real test with one thread, and shares
  most of its memory.
- **P3: the lowered forms** of each form of projectured can be stored, and the program from
  them is the program from text.
- **P5: an edit of function bodies** gives few new pieces of machine code.
- **The check of the records** of 127,000 parts takes 38 s on projectured (§11.3 of
  `documentation/design/architecture.md`).

## 2. The claims

Each decision of the design stands on a claim. A probe can show a claim wrong; the last column
says what the design does then.

| claim | decisions | requirements | what would show it wrong | the design then |
|---|---|---|---|---|
| C1 Most of the work of a cycle is work that the store skips: inference, the codegen of Julia and LLVM. | S2, S3 | R3, R9, R34 | The load, the lowering and the top level take most of the time of a cycle. | The third level (lowered forms, an image for each tree) comes before the levels of inference and code. |
| C2 A tree takes what another tree made: a new worktree of a built commit infers and compiles nothing. | S1, S2 | R8, R9, R34 | The keys differ between trees (the names of closures, §11.5; the paths), or a new tree pays about what a build pays. | The keys that do not depend on a process come first (decision 4, rule 2 of the long-term design). |
| C3 A stored result of inference gives the same program as inference, and its check costs much less than the inference that it saves. | S2, S6 | R20, R3, R34 | The digest of a program differs from a fresh load, or a check costs about what the inference costs. | The store keeps only code, as today; or the check takes a cheaper key. |
| C4 The split after the codegen of Julia costs little: the IR is small, and its round trip is short against LLVM. | S3 | R5, R26, R9 | The codegen of Julia is most of stage 6, or the round trip takes about what LLVM takes. | The tree process makes its own objects, and the code process only writes the store. |
| C5 Packs that processes map share their code pages, keep the speed of the code, and start fast. | S4 | R16, R4, R27, R26 | The proportional size of the code does not fall with more processes; a workload with calls through the table is slower than stock beyond the noise; to map and fill takes longer than the load of an image. | Each process keeps a copy of its code, as today; or calls are direct inside a pack, with a table only between packs. |
| C6 One Julia thread in a tree process is enough. | S5 | R3, R5 | The serial part of a cycle (the top level and inference) is most of its wall time. | Inference on many threads in the tree process, with a fork for the trial that handles threads (§11.4). |
| C7 A fault stays in its process. | S5 | R28, R29 | A running process loses code when the code process dies, or a kill leaves a part of a file in the store. | The writes of the store and the mapping of the packs change. |
| C8 Claims in files coordinate the trees about as well as a code process (section 16 of the design). | S7 | R9, R34, R3, R5, R28 | The trees do much work twice, or wait long, or the tree of a person is slow while the trees of agents build. | The code process stays, and decision 11 of the long-term design holds. |

## 3. The cases

- **The programs.** The generated test project (`bench/generate.jl`) at each of its sizes:
  `small`, 5 packages; `medium`, 8 packages, which P4 used too; and `large`, which section 3.1
  adds. The generator makes each from a seed, with the same files on each version of Julia, so
  a probe can make them again on the machine of the measures. Each probe runs each size, so
  that a result shows how it grows with the program. Then projectured (124 packages), and the
  omnet IDE as the last check of a claim that holds (R31).
- **The edits.** Each kind of edit of `bench/edits.jl`, and the history of commits of
  `bench/history_run.jl`.
- **The trees.** 1, 2, 4 and 8 at the same time; at the same commit, and at nearby commits.
- **The scenarios of the owner.** 1 an executable; 2 package files; 3 the code in memory, at
  the first call; 4 the updates after an edit.
- **The baselines.** The way of today: the one command with a store for each app folder, and
  the writers of package files with one store. And stock Julia.
- **Each number** has its machine, the commits, the build of Julia, and the median of 3 runs,
  as P4 did.

### 3.1 The size `large` of the generator

The generator has two sizes, and the step between `medium` and projectured is large:

| program | packages | source |
|---|---|---|
| `small` | 5 | 1,735 lines |
| `medium` | 8 | 7,111 lines |
| projectured | 124 | real code |

A third size gives a point that the probes can repeat, with a history that the generator
controls, at a cost below a run on projectured. It shows how a result grows where the size
matters: the price of a check against inference (C3), the memory that processes share (C5),
the serial part of a cycle (C6).

- **The size.** One more entry of `GEN_SIZES` in `bench/generate.jl`: more units in each
  package, and more packages. Each middle package depends on the one before it, and each part
  package on the part before it (`gen_package_plan`), so each package of a size is on its
  longest chain. The proposal: 24 units, 2 middle packages and 6 part packages, which gives 10
  packages on a chain of 10 (projectured: 10), and 2.5 times the units of `medium`. The step
  fixes the counts by the goals below.
- **The goals of the shape** are those of the plan that made the generator
  (`plan/done/the-test-project-has-the-shape-and-the-history-of-real-code.md`, "The goals of
  the shape"). The shares hold at each size. The two goals that grow with the size, as a
  proposal: the widest function has 200 methods or more (`small` 30, `medium` 100,
  projectured 382), and the longest chain of packages has 10 or more.
- **The history.** At `medium`, a commit of the history adds a part package
  (`bench/history.jl`); `large` does the same.
- **The tools of the probes take the size:** `bench/generate.jl`, `bench/history.jl`,
  `bench/run.jl`, `bench/check_edits.jl` and `bench/build_memory.jl`. The gates keep `small`
  and `medium`.
- **The checks:** `bench/check_project.jl` and `bench/check_history.jl` pass for the size and
  its history; `bench/shape.jl` gives its shape against projectured; the measure of the step
  gives the time and the memory of its generation, of its first build and of a run of its
  history, against `medium` and projectured.
- **Cost:** small to medium. A change of `bench/` only, on its own branch, landed on the word
  of the owner.

## 4. The probes

### Q0 Where the time of a build and of a cycle goes (C1, C4, C6)

- **Builds:** nothing in the package. A run under `perf` samples the whole job, and the samples
  are split by library and function: the top level and the lowering, inference (`Core.Compiler`
  in the system image), the codegen of Julia (the emit functions of `libjulia-codegen`), LLVM
  (`libLLVM`), the image writer, the collector. The timings of inference of Julia give a second
  count of inference.
- **Cases:** the first build, a build after no change, and each kind of edit; the writer of a
  package file, the executable, and the apply of the loaded program; the test project at each
  size, and projectured.
- **Measures:** the share of each part in the wall time and in the processor time (R3, R34);
  the serial part, on one thread, against the part on many threads (R5); the split of stage 6
  between the codegen of Julia and LLVM.
- **Cost:** small.

### Q1 One store for each machine (C2; S1)

- **Builds:** a setting of the one command that names the store, in place of
  `<app_dir>.build/store` (`executable_places` in `src/executable.jl`). The lock of a store
  stays. The writers of package files share a store already (`bench/run.jl`).
- **Cases:** tree A builds a commit; then tree B at the same commit, and at the next commit; then
  the same edit in 4 trees. Scenarios 1 and 2.
- **Measures:** the functions that tree B infers and compiles (R8); the parts that two trees
  at nearby commits both make when nothing coordinates them, which is the most work that a
  coordination can save (R9, C8); the wall time and the
  processor time of each tree (R3, R34); the bytes of the store (R12); each part that two trees
  name differently, and why.
- **Cost:** small.

### Q2 The results of inference in the store (C2, C3; S2, S6)

**Q2a The price of a check against the price of inference.** With what exists: `install_apart`
makes a code instance from a record with no inference. For the same functions, the time of
their inference (from Q0) against the time of the check and the install of their records.

- **Cases:** the test project at each size, and projectured.
- **Measures:** the time of inference that a stored result would save, against the time of its
  check (R3, R34).
- **Cost:** small.

**Q2b The name before inference.** A store whose names have no return type, whose versions
keep the inferred code of the functions that callers inline, and that keeps a group of
functions that call each other as one unit. A tree takes each result whose record holds, and
infers only the rest.

- **Cases:** the history of the test project at each size in two trees, one a commit behind
  the other: tree B takes what tree A stored. Then projectured.
- **Measures:** the functions that tree B infers, against a build with no stored inference (R9,
  R6); the time of its checks (R3); the digest of the program of B after each commit, against a
  fresh load, and the outputs of the gates (R20); the bytes that the inferred code adds (R12);
  the parts that the check refuses for groups, about 41 in each image today (R20, R17).
- **Cost:** medium. In the package; whether a code instance with inferred code from a record
  needs a change of Julia is open.

### Q3 The split after the codegen of Julia (C4, C8; S3, S7)

- **Builds:** on a local branch of our Julia, `jl_emit_objects` (change 1) writes the LLVM IR of
  each part before its optimization, and a second entry makes the object from such IR. A second
  process takes the IR over a socket and answers the object.
- **Cases:** the parts of a build of the test project at each size, and of projectured; one tree, and 4
  trees at once to one code process.
- **Measures:** the time of the codegen of Julia and of LLVM for each part (R3); the bytes of the
  IR and the time of its round trip (R26); the cores that the code process uses (R5); whether
  the object from the second process has the bytes of the object of today (R17); the work that
  the key of the IR saves when 4 trees build (R9, R34).
- **And LLVM in each tree:** the same builds with LLVM in each tree process, and a job server
  that caps the threads of LLVM of the machine. The measure that compares the two: the wall
  time of the tree of a person while 8 trees of agents build (R3, R5), and the processor time
  of all (R34).
- **Cost:** large: a change of Julia, on a local branch.

### Q4 Packs that processes map (C5; S4)

**Q4a The code that processes share today.** 1, 2 and 4 processes that start with the image of
the test project at each size, and of projectured, and run a workload.

- **Measures:** the proportional size (`Pss`) of each process against its resident size, and
  the part of it that is code of the image, code installed from parts, and code that the JIT
  made (R16, R4). `bench/land_run.jl` sums the proportional sizes.
- **Cost:** small.

**Q4b The price of a call through a table.** The code of the parts made so that each call and
each slot goes through a table beside the code, as a shared library calls; against direct
calls, as the parts link today.

- **Cases:** the workloads of the test project at each size, and a short benchmark of small
  calls.
- **Measures:** the time of each workload against the image of stock (R27).
- **Cost:** medium: a change of the code generation of a call, on a local branch of Julia.

**Q4c A pack that processes map.** The parts of a build linked into one shared object whose
calls and slots go through its table. A small loader maps it read only and fills the table of
each process, as `jl_install_objects` links parts today.

- **Cases:** 1, 2 and 4 processes of the test project at each size; then projectured.
- **Measures:** the proportional size of the code (R16); the time to map and fill at the start
  (R26); the outputs and the stack traces of the workload (R20, R33).
- **Cost:** large.

### Q5 Faults (C7; S5)

- **Builds:** the faults, on the form that the owner chose after round 2 and the packs of Q4c:
  a kill of the code process during a request, or of a tree that holds claims or appends to a
  pack; IR that the verifier of LLVM refuses; a tree process that crashes, and one that hangs;
  a full disk during a write of the store.
- **Measures:** what each other tree and each running process sees; the store after each fault;
  the time until the other trees go on (R28, R29).
- **Cost:** small, after Q4c.

### Q6 Claims against a code process (C8; S7)

- **Builds:** the lookup of Q2b with two coordinations: claim files with a lock of the kernel
  (`flock`), where a tree that holds a claim waits for another one up to a time limit; and a
  small coordinator process that holds the claims and finds each cycle of waits. LLVM runs in
  each tree in both, so that only the coordination differs; Q3 compares the place of LLVM.
- **The units of a claim** (section 16.1 of the design): a name with the time limit; a group of
  functions that call each other, known from the edges of earlier results; and the whole set
  of an edit.
- **Cases:** 2, 4 and 8 trees: at one commit with one edit; at nearby commits; with different
  first functions, a build beside a test, so that their calls meet in the middle of the call
  graph; at each size, and on projectured. A kill of a tree that holds claims, and of the
  coordinator.
- **Measures:** for each unit and each coordination: the names that more than one tree infers
  or compiles, and their processor time (R9, R34); the time of the waits, and the waits that
  the time limit ended (R3); the time to find the groups and the sets; the wall time
  of each tree (R3); what each other tree sees after a kill (R28).
- **Cost:** medium, after Q2b. No change of Julia.

## 5. The order

The probes go from cheap to expensive, and the claims that would change most of the design
come first. After each round the owner decides on each claim that the round measured.

0. **Before round 1:** the size `large` of the generator (section 3.1).
1. **Round 1, with no change of Julia:** Q0, Q1, Q2a, Q4a. They answer C1 and C6, the half of
   C2 that needs no new store, the price of a check of C3, and the baseline of C5.
2. **Round 2:** Q2b, then Q3, Q6 and Q4b. They answer C3, C4, C8, and the speed of C5. After
   round 2 the owner chooses between the form with a code process and the form with claims,
   so that round 3 builds the packs and the faults of one form. Q4b and Q4c, the
   largest, wait for the results of round 1 (section 7).
3. **Round 3:** Q4c, Q5, for the chosen form. They answer the sharing and the start of C5,
   and C7.

When the claims hold, the decided decisions go into the overview plan
(`plan/pending/the-compiler-server-meets-its-requirements.md`, sections 3.2 and 3.7) and into
the long-term design in projectured-julia, and the design becomes a plan of work.

## 6. Where the results go

- The column "result" of section 12 of the design, and a section of the design for each probe
  with its numbers.
- The scripts of a probe, with a README of kind `study`, in `documentation/study/<probe>/`.
- A new tool that measures a requirement goes into section 5 of the requirements.

## 7. The answers of the owner

The owner answered the four open points of the draft on 2026-12-06:

1. **When the probes run:** after the switch. The owner: "wait for switch".
2. **Where they run:** on the machine of the measures of §11.3, where the Julia of the package
   is built. The owner: "same machine".
3. **The order of section 5** holds. The owner: "right".
4. **Q4b and Q4c wait for the results of round 1.** The owner: "yes".

The owner also asked for the size `medium` of the test project: "Shouldn't we also test the
medium project? IIRC we generated test projects with different sizes on my machine." Each
probe runs each size (section 3). The owner then asked whether a large generated project
exists ("Is there a large generated project as well or there isn't?"). There is none, and the
owner agreed to add one before round 1 ("Yes"; section 3.1).

The owner then asked whether the code process earns its place, with the idea of claim files
in the store (section 16 of the design), and decided how to choose (2026-12-06): "We should
probe the current and this new design against the requirements and choose based on that.
Decision 11 may be overturned if necessary. Performance measures drive the design." So the
claim C8 and the probe Q6 measure the two forms, Q3 measures LLVM in each tree too, and the
owner chooses the form after round 2 (section 5).
