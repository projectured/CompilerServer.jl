# The development cycle of coding agents: constraints, goals, issues and solutions

> **Kind:** why · **For:** developer · **Status:** current · **Stands on:** [requirements.md](../requirement/requirements.md)

This document lists what the development cycle of coding agents needs, where stock Julia falls
short, and which solutions this project proposes. It assumes only stock Julia and Revise, and it
gives no numbers. [tour.md](tour.md) has the numbers and the whole design.

**Setting:** many coding agents on one machine. Each has its own checkout of the same project, and
they edit and run tests, probes and builds concurrently.

## Constraints

- **Correctness:** each run gives the result of a fresh Julia process on the same sources.
- **No unsupported edits:** an edit that the fast path cannot handle takes a slower path. It never
  gives an error or a stale result.
- **Isolation:** a crash, a hang or an out-of-memory kill in one run affects no other run and no
  cache.
- **Stock compiler:** no second implementation of inference, code generation or image loading.
- **Small changes to Julia:** few, and upstreamable.
- **Existing tools keep working:** Pkg, stack traces, debuggers, profilers, coverage.
- **Linux first:** slower paths are acceptable on macOS and Windows.

## Optimization goals

The first goal of each group has the highest priority.

### The edit-run cycle

- **Request-to-result latency:** from the moment an agent starts a run to its result, with queueing,
  package load and compilation included.
- **Scaling with project size:** the latency after an edit depends on what the edit affects, not on
  the size of the project.
- **Cold-start latency:** from `git worktree add` to the first result.
- **First-call latency:** the compilation that a new process does before its first useful work.

### The machine

- **Marginal memory per checkout:** what one more checkout adds to the memory use of the machine,
  not the size of one process.
- **CPU time per request:** summed over all processes, with servers and background work included.
- **Repeated compilation:** how often the same code is compiled again in another process, in another
  checkout or on CI.
- **Peak memory of a build:** it decides what else can run next to the build.
- **Parallelism of a build:** how much of it uses the idle cores.
- **Disk space and I/O** of the caches.

### The products

- **Run-time performance:** incrementally built code is as fast as code from a full build.
- **Reproducibility:** the same sources give the same bytes, in each checkout and on each machine of
  the same kind.
- **Size** of executables and package images.
- **Full-build time.**

### The developer experience

- **Explainability:** each build reports what it compiled again, and why.
- **Live update:** a running application takes an edit without a restart.

### Known conflicts between the goals

- Latency and memory: a warm process for each checkout is fast, but it holds the whole program.
- One agent and all agents: a build that takes every core delays the other builds.
- First-call latency and build time: code compiled ahead of time is code that the run possibly never
  calls.
- Request-to-result latency and run-time performance: a lower optimization level compiles faster and
  runs slower.

## What Julia 1.14 already has

Stock Julia in this document is 1.14. It has an **object cache for the JIT**
([#61527](https://github.com/JuliaLang/julia/pull/61527)), which is on by default. The object files
are in one database in the depot, and all processes that use the depot share it. The key is a hash
of the LLVM module before optimization.

- **What it saves:** the LLVM optimization and the generation of machine code, when a later process
  compiles the same module. Inference and the generation of LLVM IR still run.
- **Package images do not use it.** A writer of a package image sends all its functions through LLVM
  again. The open draft [#64480](https://github.com/JuliaLang/julia/pull/64480) adds this.
- **Checkouts do not share the code of their own packages.** The module holds debug information with
  the absolute path of the source file and the line numbers. So the same function in another checkout
  has another key, and so does a function that moved by one line.

## Current issues

### Plain stock Julia (a new process for each run)

- **Inference results die with the process.** Each run infers again, and generates LLVM IR again, for
  whatever the package images do not cover, even when nothing changed since the last run. The object
  cache of the JIT saves only the LLVM work after that.
- **The unit of caching is the package.** An edit of one method body recompiles its whole package,
  and then every package that depends on it, because a cache is valid only for the exact builds of
  its dependencies.
- **Precompile workloads only move the cost.** With a workload, each recompile after an edit also
  compiles code that the run does not need. Without one, each run compiles at the first call.
- **Checkouts do not share caches.** A cache is tied to the path of its source file, so a new
  checkout compiles every package of the project again, even when the sources are identical. Only
  registered dependencies are shared, through the depot.
- **Processes share little memory.** They share the machine code of the package images. The heap,
  the relocated data of the images and the JIT code are private to each process.

### Stock Julia and Revise (a warm session for each checkout)

- **Invalidation does not check whether anything changed for the caller.** A new method body
  invalidates its callers transitively, even when its inferred return type and effects stay the
  same. After an edit in low-level code, a warm session compiles much of the program again.
- **The new code goes into no package image.** The object cache of the JIT keeps its machine code, but
  a restarted session infers it again. A session in another checkout with the same edit also compiles
  it again, because the path of the source file is part of the key.
- **A process holds one version of the program.** Each checkout needs its own session with a full
  copy of the loaded program, and concurrent runs in one checkout need several. Sessions also grow,
  because the code of replaced methods is not freed.
- **A warm session is not a fresh process.** State from earlier runs remains. Some edits also do not
  propagate, for example a changed macro to the code that already expanded it, or a changed constant
  to the definitions that were computed from it. The run then silently gives a stale result.
- **Runs are not isolated.** A crash, a hang or an out-of-memory kill in one run takes the warm
  session with it, and the next run pays the cold start.
- **Anything outside the session pays the full price.** Revise does not update the precompile caches
  on disk, so a build, a script or a test in its own process finds stale caches.

### Both

- **Memory limits the number of agents.** When the processes fill the memory, runs wait in a queue
  while cores are idle.
- **An application or system image is all-or-nothing.** After an edit of one method, the whole image
  is compiled, serialized and linked again.
- **Builds are not reproducible.** Memory addresses and random build ids get into the cache files.
  So the same sources give different bytes, and caches cannot be shared or compared by content.

## Proposed solutions

### Implemented in a package, with changes to Julia

- **Object cache per function.** The machine code of each method instance is an object file in a
  store that all processes and checkouts share. A build takes the object when nothing that the code
  depends on has changed, and only the rest goes through LLVM. This saves CPU time. It does not
  lower the latency alone, because each process still loads and infers.
  - Difference from the object cache of the JIT in 1.14: it serves the writers of package images and
    of application images. It finds an object by the place of the method in its package, not by an
    absolute path, so checkouts share the objects. Then it checks the source and the dependencies. A
    hit also skips the generation of LLVM IR. Both caches have one limit in common: the line number
    is part of the key, so a function that moved by one line is compiled again.
  - Addresses: the package as the unit of caching, checkouts that do not share caches.
- **Deltas on top of an image.** An edit becomes a small package image with only the new methods and
  their code. The stock loader loads it on top of the existing image.
  - Addresses: images that are all-or-nothing.
- **Dependency tracking for top-level code.** The runtime records which methods and bindings each
  top-level expression used. When a macro or a constant changes, the expressions that used it are
  evaluated again.
  - Addresses: edits that do not propagate.
- **Reproducible images.** Orders and ids come from content, not from memory addresses.
  - Addresses: builds that are not reproducible, caches that cannot be shared by content.

### Prototype, Linux only

- **A tree of forked processes.** The root process loads the base version, and then it only forks.
  Each commit and each checkout is a fork that loads its delta, and each run is a fork of its
  checkout. All of them share memory pages copy-on-write. This needs a garbage collector that does
  not write to the inherited heap, and threads that work after a fork.
  - Addresses: one version for each process, private memory, state from earlier runs, runs that are
    not isolated.
- **Compilation in a child that exits.** A fork of the checkout process applies the edit, compiles,
  writes the delta to disk and exits. The memory of the compiler goes back to the system, and the
  code survives a restart.
  - Addresses: code that stays in the session, sessions that grow.
- **Compile only what the runs call.** The calls of each test are recorded once. After an edit, only
  the invalidated code among those calls is compiled, and a test that the edit does not reach does
  not run. A test that also depends on a data file or the clock must declare it.
  - Addresses: precompile workloads that compile too much.

### Experimental, correctness is not proven

- **Stop the invalidation when the inference result is equal.** The compiler records what each
  caller took from a callee: only the inferred result, an inlined body, or a value computed at
  compile time. A caller that took only the inferred result keeps its code when that result is
  equal. Tests found cases that keep stale code. So the record must name everything that the
  compiler used, and code without a complete record must be compiled again.
  - Addresses: invalidation that does not check whether anything changed.

**Not solved yet:** live update of a running application, and macOS and Windows.

## Where the details are

| solution | document |
| --- | --- |
| object cache per function | [tour-server.md](tour-server.md), A1 to A3; [compile-apart.md](compile-apart.md) |
| deltas on top of an image | [tour-server.md](tour-server.md), B1 and B2; [architecture.md](architecture.md) |
| dependency tracking for top-level code | [tour-julia.md](tour-julia.md), section 2.2 |
| reproducible images | [tour-julia.md](tour-julia.md), Part 3; [linked-products.md](linked-products.md) |
| a tree of forked processes | [tour-server.md](tour-server.md), C1 to C9; [holder-tree](../study/one-server/holder-tree/README.md) |
| compilation in a child that exits | [tour-server.md](tour-server.md), C4 |
| compile only what the runs call | [tour-server.md](tour-server.md), D1 and D2 |
| stop the invalidation when the inference result is equal | [tour-server.md](tour-server.md), D3; [equal-summary](../study/one-server/equal-summary/README.md) |
