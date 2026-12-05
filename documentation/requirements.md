# The requirements of the compiler server

Status: 2026-12-05. A first form. The owner gave the requirements. This
document says them in the words of `docs/architecture.md`, and it shows how
they relate. The weights are open (section 3).

## 1. How to read the requirements

- Most requirements give a direction: less time, less memory, more reuse. A
  direction is not a strict rule and not a limit. When the rest stays equal,
  a plan that moves the product in the direction of a requirement is better
  on that point.
- Some directions oppose each other: a gain in one costs another. Section 4
  names the known trade-offs, with what the docs measured.
- The requirements are not equal. Some weigh more than others.
- So each plan names the requirements that it serves and those that it costs,
  with a measure of each, and it says why the trade is right.

Each requirement has a number, R1 to R19. A plan cites it by that number.

## 2. The requirements

### 2.1 Stock Julia

**R1. Few changes of Julia.** The package needs as few changes of stock Julia
as it can, in lines and in places. Each change is work at each new version of
Julia, and upstream must review it. The changes of today are in
`docs/julia-changes.md`.

**R2. The compiler of stock Julia does the work.** The package uses the stages
of stock Julia: inference, the code generation by LLVM, the image writer, the
loader. It does not write its own form of a stage that Julia has. The package
decides what goes through the stages, and what comes from earlier results.

### 2.2 The cost of a build

**R3. Short wall time.** A build ends soon. This holds for each kind of build:
the first build, a build after an edit, and a build after no change.

**R4. Little memory.** A build needs little memory, on average and at its
peak. This holds for the whole job (all processes of the build) and for its
largest process.

**R5. Busy cores.** A build gives work to each core of the machine while it
has work. Its steps run in parallel where they can.

### 2.3 Reuse of results

**R6. Incremental.** The work of a build after an edit follows the size of the
edit, not the size of the program.

**R7. Reuse across edits.** A result of an earlier build serves a later build
when nothing that it depends on changed.

**R8. Sharing between versions at the same time.** Worktrees, branches and
agents that hold different versions of one project share the results that
their versions have in common. This holds also while they build at the same
time.

**R9. No computation twice.** A computation with the same inputs runs once.
Its result is stored under a key from its content (a hash of its inputs), so
each build that needs it finds it: in the same build, after an edit, or in
another worktree.

### 2.4 The products and the disk

**R10. Small executables.** The app folder of an executable, and its image,
are small.

**R11. Small package files.** The package files (`.ji` and `.so`) are small.

**R12. Little disk space.** The state of the builds needs little disk: the
store of parts, the base folders, the work folders.

**R13. Little disk access.** A build reads and writes few bytes and few files.

### 2.5 The running program

**R14. New code in a running process.** A process that runs can take the code
of an edit with no new start.

**R15. Compile at the first call.** The program can run code that no build
compiled ahead: Julia compiles such code when the program calls it the first
time.

**R16. Shared code memory.** Processes that run the same code hold one copy of
it in memory.

### 2.6 Determinism and equality with stock

**R17. Deterministic builds.** A build can run in a mode in which the same
inputs give the same bytes.

**R18. Builds equal to stock.** A build can run in a mode in which its product
is that of stock Julia. This mode can need changes of Julia, as few as it can
(R1). It is the reference: a product of a fast way is compared with it, to
find a fault.

**R19. Free builds.** Outside the modes of R17 and R18, a build may give other
bytes in each run, and a product that stock Julia does not give, when that
makes it faster or smaller.

## 3. The weights

Open: the owner names which requirements weigh most.

## 4. How the requirements relate

### 4.1 Requirements that serve each other

- **R6 to R9 are one goal, seen from four sides.** R6 is the property: the
  work follows the edit. R7 is reuse in time, and R8 is reuse in space. R9 is
  the mechanism of both: a key from content finds a result, whatever build
  made it. R6 can hold with no store. The server of the merged branch is
  incremental because it holds the program in its memory (§7 of
  `docs/architecture.md`). CompilerServer.jl keeps its results in a store
  (§8).
- **R9 is wider than R7 and R8.** It also counts work that one cycle does two
  times. Today the loaded process infers the cone, and then each writer loads,
  evaluates and infers its whole package again (§10).
- **R17 serves R9.** A key from content needs a result that does not depend on
  the history of the process or on its folder. Two facts: Julia names a
  closure by what the process evaluated before, so 576 parts of each edit
  could not go from the loaded process to a writer (§11.5). The debug
  information named the folder of the worktree in 841 of 1,627 parts, until
  change 10 of `docs/julia-changes.md`.
- **R14 and R15 can serve R9.** Code that a running process needs can come
  from the store and not from its JIT: `jl_install_objects` (change 3) links
  parts into a running process with no LLVM. No product uses it yet.
- **R5 serves R3**, where the work can run in parallel.
- **R1 and R2 mostly serve each other.** A stage that stock Julia does needs no
  change of Julia.

### 4.2 Trade-offs

| requirements | how they oppose | what the docs measured |
|---|---|---|
| R1, R2 against R3, R6 | Stock Julia makes each product in one process that does all seven stages (§3). A fast way needs hooks into the stages, or a writer of its own. | The merged branch is fast with about 4,600 lines of C, which upstream will not take (§7.6). With the stock image writer, the write of the whole image of projectured takes 29 s for each edit (§11.6). |
| R3 against R4 | Less memory can cost time. A process that stays costs memory, to save the time of a load. | A heap limit of 2 times the live data lowered the largest process from 2,530 to 2,857 MiB to 2,161 MiB, and it added 71 s to a build of 144 s (§11.3). The two do not always oppose: the groups of the driver gave 144 s against 162 s, and a peak of 3,740 MiB against 5,143 MiB (§11.3). |
| R5 against R4 | Work in parallel holds the data of more work at once. | Not measured. |
| R5 against R3 | The fast trial of an apply needs a fork, and the fork needs one thread. | The trial by a fork works only on Linux, in a process with one Julia thread and one GC thread (§11.4). |
| R4 against R17 | An order of the work that saves memory gives another order of the bytes. | With the groups of the driver, the order of the functions in the image follows the order of the work, so two such images do not have the same bytes (§11.3). |
| R7, R9 against R3, R13 | A small unit of reuse finds more to reuse, and it costs a check and a file for each unit. | The check of the records of 127,000 parts takes 38 s on projectured (§11.3). The linker of the image of the omnet IDE reads up to 130,042 object files (§11.3). |
| R7, R8, R9 against R12 | Each kept result costs disk until a cleanup removes it. | Not measured. |
| R3 against R10 | A small file beside the image is fast to write, and the image keeps the old code. | The file of changes takes 0.3 to 1.4 s for an edit of the small test project, and the image keeps the old code until the next whole build (shape 3, §11.3). |
| R14, R15 against R10 | Compile at the first call, and new code in a running process, need the compiler in the program. | Not measured. An executable with no compiler (as `--trim` makes it) is smaller, and it can do neither. |
| R14, R15 against R16 | Code that a process compiles or takes while it runs is in its own memory. Only the code that the file of an image maps can be shared. | A process with the image of projectured has 0.81 GB resident at its start. How much two processes share is not measured (§11.7). |
| R17, R18 against R1 | Equal bytes need changes of Julia. | Changes 12 and 13, and the option `--deterministic-object-ids` (`docs/julia-changes.md`, group 2). |
| R17, R18 against R3 | Equal bytes need fixed orders and fixed ids; a fast way can need other ones. | R19 is for this case: a fast way need not hold R17 and R18, and the modes of R17 and R18 check it. |
| R10, R11 against R1 | Some gains of size need changes of Julia. | Changes 7, 8 and 9 made the image of the test project 211.0 MB, against 244.9 MB (`docs/julia-changes.md`). |
