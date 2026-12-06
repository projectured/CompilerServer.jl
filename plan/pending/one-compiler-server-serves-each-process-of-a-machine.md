# One compiler server serves each process of a machine

> **Status (2026-12-06): an analysis, in discussion. Nothing is decided.** The owner gave the
> idea on 2026-12-06 and asked for this record: "I want to further discuss this, nothing is
> decided yet, we just analyse". The analysis is the assistant's. A number "R…" is a
> requirement of `documentation/requirements.md`. A section (§) is one of
> `docs/architecture.md`, unless a line names another document.

## 1. The idea

The owner, 2026-12-06: "we could use a single compiler server for all Julia process which want
to compile executable binaries, package binaries, function first calls, source changes, etc.
And this single compiler server could serve all worktrees, agents, tests, etc. It could in use
the parts store on the file system and efficiently manage the shared memory of running
processes to maximise sharing."

The scenarios of the owner:

1. A process asks for an executable for a given source tree and its dependencies.
2. A process asks for the package binaries of a given source tree and its dependencies, which
   stock Julia can load.
3. A process asks for the machine code in memory (the parts) of a given source tree and its
   dependencies.
4. The same for the updates after a change of a source tree.

## 2. Where it stands against the long-term design

The idea is near the long-term design that the owner agreed on 2026-12-01: section 12 of
`plan/pending/an-agent-gets-a-cheap-cycle-and-a-user-gets-a-fast-application.md` in
projectured-julia.

| decision of the long-term design | what it says |
|---|---|
| 5, rule 5 | The system computes, not the process that asks. One compiler serves each process of the machine. |
| 7 | One store for each machine, for each worktree, each agent and the user. |
| 11, rule 2 | A machine has one system process. It serves each agent and the user, and it is the only writer of the store. |
| 11, rule 3 | Two agents at the same commit share one loaded program. |

## 3. The one constraint that shapes it

The compiler of Julia reads the program as live objects in the memory of its own process, and
one process can hold only one version of a module (section 12.10 of the long-term design). So
the server can not be one Julia process. It is one service of the machine:

- **a coordinator**, which holds the store, the queue of the requests, the budget of memory and
  of cores, and which process runs which version. It runs no code of a worktree;
- **one loaded program for each distinct version** in use, made from the nearest image or as a
  copy of the nearest loaded program, and dropped when no request used it for some time.

## 4. The requirements that it serves better

| requirement | why one service does better |
|---|---|
| R9, R34 | One queue sees each request, so two agents that ask for the same part get one compile. Today two writers can compile the same part at the same time. |
| R8 | One store for each machine follows from the shape; the gap of a store for each app folder goes. |
| R16 | Code in files that are named by their content: each process that maps the same file shares its pages, across worktrees too. Today each worktree has its own image file, so nothing is shared even when most of it is equal. |
| R4, the servers between builds | Loaded programs exist only for the distinct versions, in one budget of the machine, and leave when no request uses them. |
| R15 with R10 | A process asks at its first call, so a product with no compiler gets the code (allowed by R10, 2026-12-06). |
| R14 | The coordinator knows the version of each process, so it can compute a whole edit and give it to a process that asked to follow. |
| R25, R29 | One writer knows which values the processes that run still map, and no two writers race. |
| R3 | A loaded program stays warm: no start of a process for each build (about 0.5 s of an edit of 1.02 s on the small test project, §11.3), and the work can start at the hint of a watcher, before the request. |
| R17, R18, R20 | In idle time the service computes an answer again with no reuse and compares (decision 7, rule 6). |
| R30, R24 | One place sees each build, and one gateway goes to the stores of other machines. |

## 5. The difficulties that it must solve

1. **Memory shared between loaded programs.** A copy by a fork shares memory and takes 32 to
   33 ms on projectured (the long-term design, decision 6, rule 3), but:
   - it has one thread, against R5: LLVM and inference want many;
   - a full collection writes a mark into each object of the heap (§11.3), so the pages of a
     copy become its own, one by one.

   A loaded program that starts from an image file keeps more pages shared. But Julia corrects
   each pointer of an image at the start of a process, so those pages become private too,
   until the image format of upstream needs no correction (JuliaLang/julia #64840; §4.5 of the
   plan of the switch). Not measured: whether a collection writes the pages of the objects of
   an image.
2. **Code pages that processes really share.** `jl_install_objects` copies a part into the
   private memory of the JIT. Shared code needs:
   - parts that a process maps from files;
   - code pages that the load never writes: the calls and the slots go through tables of
     their own;
   - parts packed into larger files. Linux allows about 65,000 mappings for a process by
     default, and projectured has 127,000 parts (§11.3). A small part also wastes the rest of
     its page;
   - packs linked ahead, for sets of parts that are used together.

   This is the trade between a fine grain of reuse and clean pages, and it can need a change
   of Julia (R1).
3. **Package binaries that stock Julia loads** (scenario 2). The stock writer writes a package
   file only from a process that loaded the package from its sources in the output mode, so
   each package needs a writer that does the stages 1 to 5 again; or the link of
   `docs/linked-products.md`; or our own load in place of the stock one. And:
   - a package file names the build ids of the files below it: the cascade stays;
   - a package file holds the absolute path of its sources, so a worktree outside the depot
     gets a file of its own;
   - the output mode is set for a whole process at its start, so one loaded program does not
     serve both an image and package files.
4. **Parts in a process that runs** (scenario 3). Machine code is correct only against the
   definitions that it was compiled for. So the coordinator knows the exact version of each
   process, and the definitions come first, from an image, a bundle or lowered forms. A part of
   another version gives wrong code with no error (R20).
5. **Updates for each kind of product** (scenario 4). An executable gets a small file or a whole
   image. Package files meet the cascade of the build ids. A process that runs meets the
   spectrum of R14: an edit whole or not at all, with the full or the weaker promise.
6. **One point of failure.** A bad edit of one worktree crashes only its own loaded program. The
   coordinator starts again from what the disk holds (R28). A process still runs when the
   service is down: with a compiler it uses its own JIT; with no compiler it gets an error or
   the code that its build compiled ahead.
7. **Scheduling.** A first call or an edit of a person goes before a bundle in the background.
   The service needs a budget of memory and of cores for the machine (decision 11, rule 5), the
   rule of which loaded program leaves first, and one compile for requests that are equal.
8. **Keys that do not depend on a process.** The names of closures from the history of a process
   (§11.5), the paths of the sources, and the object ids must go, or the sharing between
   worktrees breaks.
9. **The time of a first call.** A request to the service at the first call adds a wait (R26). So
   each kind of process has the list of what it asked for before, and the service computes it
   ahead (decision 5, rule 4).
10. **Versions.** More than one build of Julia and more than one version of the service can be on
    one machine. Each answer names the build that made it (decision 7, rule 3).
11. **Tools and platforms.** Debuggers and profilers must know the code that a process mapped
    from packs (R33). A fork, the soft-dirty bits and `/proc/self/mem` are Linux only (R32).
12. **Trust.** The service runs the top-level code of each worktree. That holds for one user on
    one machine, when the code of a worktree runs only in its own loaded program and never in
    the coordinator.

## 6. The requirements that it makes harder

| requirement | why |
|---|---|
| R28 | The service is one point of failure for each process of the machine. |
| R5 | A loaded program made by a fork has one thread. |
| R1 | New hooks: the request at the first call, and maybe a format of mapped code. |
| R26 | A first call goes through the service. |

## 7. Where it fits the order

The switch does not need it. In the order of the overview plan
(`the-compiler-server-meets-its-requirements.md`, section 4), the first step toward it is the
item "one shared store for the one command" of tier 2 (R8). Most of the rest is in tier 3:
the first call from the store (R15), a process that follows edits (R14), the memory that
processes share (R16), and the values between machines (R24).

## 8. Open points for the discussion

1. The shape: one coordinator and a loaded program for each distinct version. Or another
   shape?
2. How a loaded program starts: a copy by a fork (fast, one thread), a start from an image file
   (more pages shared after #64840), or a full process (each thread, no sharing).
3. The code of a process that runs: mapped packs, the install of `jl_install_objects`, or both;
   and the grain of a pack.
4. Scenario 2: do package binaries for stock Julia come from writer processes, from the link,
   or not from the service?
5. A process when the service is down: its own JIT, an error, or code compiled ahead.
6. The reach of one service: one for each user of a machine, and one for each build of Julia?
7. Where this analysis goes when it is decided: into this package's overview plan, or into the
   long-term design in projectured-julia, which it extends.
