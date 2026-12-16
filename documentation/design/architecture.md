# How a build works: stock Julia, the merged branch, CompilerServer.jl

> **Kind:** decision · **For:** developer · **Status:** current · **Stands on:** [julia-changes.md](julia-changes.md), [compile-apart.md](compile-apart.md), [linked-products.md](linked-products.md)

Status: 2026-11-23. This document explains the whole build process, so that a
person can decide where the work goes next. It has three systems side by side:

- **Stock Julia**, with PackageCompiler for an executable.
- **The merged branch**: the reactive compiler in the Julia fork. It writes a
  small edit of a large application into a binary in about 10 s.
- **CompilerServer.jl** on our Julia, as it is today. The series of our Julia
  is on Julia 1.14 since 2026-12-04 (`documentation/design/julia-changes.md`). A number of
  this document from before that day is from the series on Julia master
  (1.15-DEV).

Unless a line says otherwise, a number of sections 1 to 11 is from the small
test project of `bench/` as it was up to 2026-12-03: 3 packages in a chain
(GenLow, GenMid, GenApp), about 1,100 functions of their own, 8 cores. Section 13
describes the test project of now, which has the shape and the history of real
code. The live numbers are in `STATUS.md`.

Contents:

1. [How to read the diagrams](#1-how-to-read-the-diagrams)
2. [The words](#2-the-words)
3. [The seven stages of every build](#3-the-seven-stages-of-every-build)
4. [What depends on what](#4-what-depends-on-what)
5. [The files and what they hold](#5-the-files-and-what-they-hold)
6. [System A: stock Julia](#6-system-a-stock-julia)
7. [System B: the reactive compiler of the merged branch](#7-system-b-the-reactive-compiler-of-the-merged-branch)
8. [System C: CompilerServer.jl today](#8-system-c-compilerserverjl-today)
9. [Case studies](#9-case-studies)
10. [What runs again after an edit: the systems side by side](#10-what-runs-again-after-an-edit-the-systems-side-by-side)
11. [The gap and the decisions](#11-the-gap-and-the-decisions)
12. [Where to find things](#12-where-to-find-things)
13. [The test project](#13-the-test-project)

## 1. How to read the diagrams

| picture | meaning |
|---|---|
| a blue box with round corners | a process of the operating system |
| a blue box in a frame | a step that runs in the process of the frame |
| a yellow note | a file, or a group of files |
| a green box | objects in the memory of a process; no file holds them |
| a red border, or a red box | a slow step, or a step that our code adds |
| a thin arrow into a process | the process reads the file |
| a thick arrow out of a process | the process writes the file |
| a blue arrow with dashes | a process starts another process |

The pictures are in `documentation/design/diagrams/`. Each has a Graphviz source; the script
`documentation/design/diagrams/build.sh` makes the pictures again.

## 2. The words

| word | meaning |
|---|---|
| package file | The compiled form of one package: a pair of files, `.ji` and `.so`. Julia loads it in place of the source. |
| system image | One file (`sys.so`) with the objects and the machine code of Julia itself. An executable has an image that also holds its packages. |
| base image | The system image that comes with Julia: Base and the standard libraries. |
| executable | The app folder that PackageCompiler makes: a launcher, a system image, the libraries of Julia. |
| writer | A Julia process that exists to write one product (a package file or an image), and then ends. |
| workload | A script that uses the package, so that Julia compiles what real use needs. |
| statements | The list of the calls that a workload compiled. A later build compiles the list, and does not run the workload. |
| typed code | The result of type inference for one function with given argument types. Julia calls it a code instance. |
| part | The machine code of one function, as an object file of its own, in a store. Only CompilerServer.jl has parts. |
| record | The file beside a part that says what its code read and called. A part can serve a build only when its record holds there. |
| store of parts | The folder of all parts. All worktrees and all products share one. |
| provider | The code of CompilerServer.jl that a writer calls to get machine code from parts. |
| loaded process, server | One process that stays. It holds the whole project in memory and applies each edit. |
| apply | The server takes one edit: it finds the changed expressions and evaluates them again. |
| trial | A check of an apply in a copy of the server, so that a bad edit can not damage the server. |
| cone | The typed code that one edit makes invalid: the edited function and each caller that inlined it. |
| whole build | A build that compiles all. The merged branch also calls it a founding. |
| rebuild | A build after a whole build that does again only what an edit needs. |
| overlay | In the merged branch: a small image file with only the changes against the image of the whole build. |

## 3. The seven stages of every build

Each product of Julia comes from one process that does these stages in order.
A package file and a system image differ only in how much code goes through.

![The seven stages](diagrams/pipeline.svg)

| stage | what it reads | what it makes | time in the writer of GenMid | time in the image process of the executable |
|---|---|---|---|---|
| 1 start a Julia process | the base image | a running process | 0.07 s | in the 34 s below |
| 2 load the dependencies | their package files | their objects in memory | 0.12 s | in the 34 s below |
| 3 evaluate the source | the source files | methods, types, constants in memory | 0.52 s with stage 4 | in the 34 s below |
| 4 run the workload, or compile the statements | the workload | the list of functions to compile | with stage 3 | in the 34 s below |
| 5 infer | the methods | typed code in memory | in the stages 3, 4 and 7 | about 34 s for stages 1 to 5 |
| 6 LLVM | the typed code | machine code | 0.25 s | 21.7 s on 8 threads |
| 7 serialize, link, write | all objects in memory | the files of the product | 0.14 s | about 10 s |
| all | | | 1.09 s | 68.9 s, with 2.7 s before the image process |

Three facts follow, and they explain most of this document:

- **The stages 1 to 5 leave nothing on disk.** Their results are objects in
  the memory of the writer. The file appears only in stage 7.
- **A Julia process can not give its memory to another process.** So each
  product needs a process that does the stages 1 to 5 again. This is the fixed
  cost of each build.
- **In a small package, stage 3 is the largest.** The top level of a package
  runs code (constants, macros), and the JIT compiles that code: 0.375 s of
  the 0.47 s that the load of GenLow from source takes.

## 4. What depends on what

An edit changes one top-level expression. The picture shows what follows from
it, from the text down to the products.

![What depends on what](diagrams/dependencies.svg)

The rules:

1. **The method.** A new evaluation of the expression makes a new method `f`.
2. **The cone.** The typed code of `f` is invalid, and so is the typed code of
   each caller that inlined `f`. Julia knows these callers: it keeps a link
   from `f` back to each of them, and it closes their typed code when `f`
   changes. A caller that only calls `f` stays valid when the return type of
   `f` stays.
3. **Results of the top level.** Another top-level expression can run `f`: a
   constant with `f(3)` in it, a macro that calls `f`. Its result changes with
   `f`, but its text does not. Julia does not know this dependency. A tool
   that applies edits must find it. In the test project, an edit of one leaf
   function changes the result of 24 such expressions.
4. **Machine code.** Each function of the cone needs new machine code. The
   machine code of all other functions stays correct.
5. **The package file of the edited package** changes: it holds the method,
   the typed code and the machine code.
6. **The cascade.** A package file above it names objects of the file below by
   their position in that file, and by the build id of that file. So Julia
   takes each package file above an edited package as stale, also when no
   code of it changed.
7. **The system image of an executable** holds all packages, so each edit
   changes it.

The cone is small: 12 to 21 of the about 2,200 compiled functions of the
three package files, for an edit of a leaf function. All the systems below differ in how much more than the cone they do
again.

## 5. The files and what they hold

### Files of stock Julia

| file | written by | holds | read by |
|---|---|---|---|
| source files, `Project.toml`, `Manifest.toml` | the person | the text of the packages, and their dependencies | each writer |
| `<depot>/compiled/v1.x/<Package>/<hash>.ji` | the writer of a package | a header (the source files with their hashes, the packages that it needs with their build ids); then the heap of the package: its methods, types, constants, typed code; then lists that the loader uses to join the heap with the process | each process that loads the package |
| `<depot>/compiled/v1.x/<Package>/<hash>.so` | the same writer | the machine code of the package, and tables that map each function to its typed code | the same |
| base image `sys.so` | the build of Julia | the heap and the machine code of Base and the standard libraries | each Julia process |
| statements file | a trace process | one line for each compiled call: `precompile(Tuple{typeof(f), Int})` | the image process of an executable |
| `<app>/lib/julia/sys.so` | PackageCompiler | the heap and the machine code of Julia and of all packages of the app: 189 MB | the launcher |
| `<app>/bin/<name>` | PackageCompiler | a small launcher that loads the image and calls `julia_main` | the person |

### Files of the merged branch

All of them are in the folder `reactive-store/` inside the app folder.

| file | holds |
|---|---|
| `store.toml` | the settings, the inputs of the whole build (the Julia build, the project, the workload) with a print of each, and the list of the snapshots |
| `s<N>/` (a snapshot, one for each build) | the object code that the build emitted, a copy of the tracked sources, the list of the files that the top level read (`reads.txt`), the list of the changes (`changes.txt`) |
| `trace.jl` | the statements of the workload: the roots of the image |
| `builds.txt` | one line for each build: its kind, its time, its changes |
| `server.toml` | the socket and the process id of the server |
| `<app>/lib/julia/sys.so` and the overlay beside it | the image of the whole build, and one overlay with the changes since then |

### Files of CompilerServer.jl

| file | written by | holds | read by |
|---|---|---|---|
| `<store>/pool/<name>/<version>.o` | the provider, in a writer | the machine code of one function. The name comes from the method, its place in its package, and its types. The version is a hash of the record. | the provider; the linker |
| `<store>/pool/<name>/<version>.record` | the same | what the code read and called: the method and a hash of its source, the types, the callees with the identity of what was inlined, the values of the globals that it read, the definitions of its types | the provider, to check that the part holds in this build |
| `<store>/products/<product>` | the provider | the manifest of one product: the parts that its last build took, and the counts of that build | the cleanup; the tools |
| `<store>/preludes/<hash>.jl` | the build of an executable | a small script that tells the image process which provider to call | the image process |
| package files and the app folder | writers | the same formats as stock Julia | Julia, with no change of its loader |
| `<base>/base.toml`, `<base>/snapshot/` | the loaded process that writes the first image of a file of changes | a copy of the sources of the image, their module paths, and the prints of the project files | the process of the changes, for its apply |
| `<image>.changes/Changes.so`, `Changes.ji` | the process of the changes (a package file of stock Julia) and the link | the new methods and code of an edit, and the list of what the program must do again at its start | the program, when it starts |

All formats of the store belong to CompilerServer.jl. Julia reads none of
them: it sees only object files and ordinary package files.

## 6. System A: stock Julia

### 6.1 Package files

![Stock package files](diagrams/stock-packages.svg)

1. A process loads a package (`using GenApp`). Julia compares the header of
   each package file with the sources and with the files of the dependencies.
2. For each stale package, in the order of the dependencies, Julia starts a
   writer process and waits for it.
3. Each writer does the seven stages for its package and writes the pair
   `.ji` and `.so`.
4. The first process then loads the new files and goes on.

The rule that makes a file stale: a source file with another hash, or a
dependency whose file has another build id. A new file always gets a new build
id. So an edit in GenLow starts three writers, one after the other.

What stock Julia can not use again:

- Nothing below a whole package. One changed function compiles the whole
  package again.
- Nothing from another worktree. A package file holds the absolute path of
  its sources.

Numbers: the first build 4.69 s; an edit of a leaf function 3.82 s (CPU time
7.37 s); the peak memory of a writer 490 MiB.

### 6.2 The executable

![Stock executable](diagrams/stock-executable.svg)

1. The build process (`PackageCompiler.create_app`) starts a trace process.
   It runs the workload and writes each compiled call into the statements.
2. It starts the image process. This process loads the 3 packages **from
   their sources**, not from their package files. It compiles the statements.
   Then it sends all functions through LLVM, also those of Base that the base
   image already has: 32,000 functions.
3. The image process serializes all objects and writes an archive.
4. A linker makes `sys.so` from the archive.
5. The bundle step copies the libraries of Julia and compiles the launcher.

Nothing of an earlier build is used again. Numbers: the first build 78.4 s,
after an edit 72.2 s, CPU time 198 s, peak memory 5,633 MiB. The executable
starts in 78 ms.

## 7. System B: the reactive compiler of the merged branch

### 7.1 The idea

A compiler process stays alive and holds the whole program. After an edit, it
evaluates only the changed expressions, and Julia itself marks the cone as
invalid. The process compiles the cone and writes a small overlay beside the
image of the first build. The program starts from that image and applies the
overlay.

### 7.2 The processes and the files of a rebuild

![A rebuild in the merged branch](diagrams/merged-rebuild.svg)

- **The client** is the build command. It is a new process for each build.
  It checks, compares, and sends two requests to the server.
- **The server** is the process that stays. It starts from the image of the
  last build, so it holds the program with no load from source.
- **A fork** is a copy of the server that the operating system makes in
  milliseconds. The copy shares the memory of the server until one of them
  writes. The server uses a fork for two things: the trial of an edit, and the
  write of the image.

### 7.3 The whole build (the first build)

1. A trace process runs the workload once and writes `trace.jl`.
2. PackageCompiler makes the image in the format of the branch. Each function
   has a name in one table, so that a later build can call it by its name.
3. The build makes the store: the first snapshot holds the object code of all
   functions and a copy of the sources.
4. The builder links the executable with the image inside it.

A whole build of a large application takes 27 to 42 minutes and 26 to 28 GB of
memory. A small application takes 1 to 3 minutes.

### 7.4 A rebuild, step by step

| step | where | what happens | time |
|---|---|---|---|
| 1 | client | Check the inputs of the store (the Julia build, the project, the workload). Another input stops the build with its name. | |
| 2 | client | Compare the sources with the copy of the last snapshot. Nothing changed: the build ends here. | |
| 3 | server, `apply` | Diff the sources by top-level expression. Give each change an id of a catalog. Refuse a change that only a whole build can apply. | |
| 4 | fork | The trial: evaluate the edit in a copy. Compare the results of the expressions that can depend on the edit. Answer which ones changed. | |
| 5 | server | Evaluate the changed expressions. Julia closes the typed code of the cone. | 1 to 3 ms |
| 6 | server | Compile each statement of `trace.jl` again. A valid one is a lookup; an invalid one infers its cone. No workload runs. | 0.7 to 1.4 s for 3,200 statements |
| 7 | fork, `save` | LLVM for the changed functions only. | 0.6 s |
| 8 | fork | Serialize the heap of the whole program, write the tables. | 3.4 s + 1.2 s (3 million objects) |
| 9 | linker | Link the object code of the old snapshots with the new code. Dead code leaves at the link. | 1.4 s |
| 10 | client | Write the new snapshot into the store. | |

Measured, with a server:

| application | rebuild after an edit | start of the program |
|---|---|---|
| a small sample (65,000 functions), image written whole | 7.0 to 7.6 s | |
| the same, image written as an overlay | 2.4 to 2.6 s | |
| a large application (projectured) | 9.0 s | 60 ms after a whole build, 110 ms with an overlay |
| a second large application | 11.9 s | 72 ms after a whole build, 150 ms with an overlay |

### 7.5 Why it is fast

| mechanism | which cost it removes |
|---|---|
| The server holds the program. | Stages 1 to 3: no start, no load, no evaluation of unchanged code. |
| "Valid in the world of now" is the test for reuse. Julia already closes the typed code of the cone. | No record of what each function read, and no check of 32,000 records. |
| The statements of the trace stand for the workload. | Stage 4: no build runs the program. |
| A function of the image has a name, and new code calls it by that name. | Stage 6 for all code that did not change. |
| The fork. | A copy of the program for the trial and for the write, with no load. The server stays as it was. |
| The overlay. | Most of stage 7: the image of the first build stays on disk. |

### 7.6 What it costs, and why it is not the product

- It is a patch of the Julia runtime: about 4,600 lines of C, with an image
  format of its own. Upstream Julia will not take it.
- A fork of a Julia process is not supported by upstream Julia, and its
  reviewers said that it will not be. The branch has its own function for it.
  A package can do the same with no change of Julia: see 11.4.
- A store belongs to one app folder and one checkout: it holds absolute paths.
  Worktrees and agents do not share it.
- The image of a rebuild keeps some data of dead functions until the next
  whole build. When the overlay holds more than 2 % of the code, the base is
  written again (35 to 43 s for a large application).
- The first build is long (27 to 42 minutes).

## 8. System C: CompilerServer.jl today

### 8.1 The idea

The same goal, with changes of Julia that upstream can take. The machine code
of each function is a **part** in a store that all builds share. A writer of
stock Julia asks the store before it compiles. A loaded process applies edits.

The package has two halves today, and they are **not joined**:

| half | what it does | what it does not do |
|---|---|---|
| Writers with parts (`write_parts.jl`, `provider.jl`, `apart.jl`, `store.jl`) | A writer of a package file or of an image takes machine code from parts. It skips stage 6 for them. | It still does the stages 1 to 5 and 7 in a new process for each product. |
| The loaded process (`loader.jl`, `child.jl`, `replay.jl`, `server.jl`) | It keeps the project loaded and applies each edit as a whole build does, or refuses it. | It writes no product and no part. Only a measure script (`bench/reactive.jl`) connects it to the store. |

### 8.2 The changes of Julia

The Julia branch has 34 commits on Julia 1.14. `documentation/design/julia-changes.md` names
the branch and lists each change with its lines. The three entry points:

| entry point | what it does |
|---|---|
| `jl_emit_objects` | Compile a list of typed code into one object file for each function. A call to another function stays a symbol. |
| `jl_set_code_parts` | A writer calls a provider at its end, and takes the object files that the provider answers in place of its own LLVM work. |
| `jl_install_objects` | Link object files into a running process with no LLVM. No product uses it yet. |

One option, `--deterministic-object-ids`, and some fixes of order make two
builds of the same sources write the same bytes.

### 8.3 A package file with parts

![A writer with parts](diagrams/parts-writer.svg)

The writer is the writer of stock Julia. It does the stages 1 to 5. Then Julia
calls the provider with the list of the typed code. For each function, the
provider:

1. computes the name of its part;
2. looks the name up in the pool;
3. checks each version of the record against this process: the same source,
   the same types, the same callees, the same values of the globals;
4. answers the object file of the version that holds, or compiles a new part
   and writes it into the pool. A new part serves by the same check, on its
   record in the pool. So a build that makes a part takes the parts that a
   later build of the same code takes, and the writer compiles the same
   functions in both (26 of 46,127 in the test project, medium): the two
   images have the same code.

The writer then links the object files and writes the package file. The file
gets a build id from its content. So a package whose bytes did not change
keeps its id, and the packages above it stay valid: after an edit of a
comment, one writer runs (0.87 s) and not three (3.62 s).

Numbers: an edit of a leaf function 3.94 s, with 21 new parts (stock 3.82 s);
CPU time 4.12 s (stock 7.37 s); a new worktree of the same commit compiles no
function.

### 8.4 The executable with parts

![The executable with parts](diagrams/parts-executable.svg)

The build is a whole PackageCompiler run, with the provider in the image
process. An image whose writer made new parts holds other objects than an
image whose writer only took parts. So that each build gives the same bytes,
the build runs once more when the first pass made a part.

Numbers: 56.9 s when each part is in the store (stock 71.3 s), 110.3 s after
an edit, 160.8 s for the first build (stock 78.4 s). Where the 56.9 s go: 2 s
before the image process, 34 s for the stages 1 to 5, 8 s for the provider to
check 32,000 records, 9 s to serialize and link.

### 8.5 The loaded process

![The loaded process today](diagrams/loaded-process.svg)

The loaded process is the server of the merged branch without the two things
that stock Julia does not give: the image that it can start from, and the
fork.

- It loads the project from a copy of the sources (5.5 s), not from an image.
- It applies an edit with the same rules as the merged branch. Its own work
  is 0.40 s.
- For the trial and for the check of the load order, it forks, when it has
  one Julia thread (11.4). The trial is the larger one: it evaluates again
  each expression whose result can depend on an edit (97 here) and compares
  the results: 2.1 s. The check of the load order takes 0.3 s.
- A process that can not fork starts a **new process** for each check, and
  each one loads the whole project again: 4.5 s and 3.9 s here, and minutes
  for a large project.
- It can not write an image or a package file. The products come from the
  writers of 8.3 and 8.4, which load the project once more.

### 8.6 A link of package files

`src/link.jl` is a first prototype for the cascade. When package A is written
again, it writes the file of a package B above A with no run of B: it reads
the file of B, maps each reference into A to the new place, and writes the
file with new checksums. A gate compares the result with a whole build, byte
for byte. No build uses it yet.

## 9. Case studies

### Case 1: a build from scratch

| system | what runs | what is written | time, memory |
|---|---|---|---|
| stock, package files | 3 writers, one after the other, each with all 7 stages | 3 package file pairs | 4.69 s, 490 MiB |
| stock, executable | the trace process, the image process (all 7 stages for 32,000 functions), the linker | the app folder | 78.4 s, 5,681 MiB |
| CompilerServer.jl, package files | the same 3 writers; each also compiles each function as a part | 3 package file pairs; 2,236 parts in the store | 6.74 s, 510 MiB |
| CompilerServer.jl, executable | two whole PackageCompiler runs: the first makes 32,640 parts, the second only takes them | the app folder; the parts | 160.8 s, 4,591 MiB |
| merged branch | the trace process, a whole PackageCompiler run in the format of the branch, the link of the executable | the app folder, the store with its first snapshot | 1 to 3 minutes for a small app; 27 to 42 minutes and 26 to 28 GB for a large one |

### Case 2: build again, and nothing changed

| system | what runs | time |
|---|---|---|
| stock, package files | Julia reads the headers and finds each file fresh. No writer starts. | milliseconds |
| stock, executable | PackageCompiler has no check. The whole build runs again. | 71.3 s |
| CompilerServer.jl, package files | As stock: no writer starts. | milliseconds |
| CompilerServer.jl, executable | No check either. One whole run; each of the 32,000 functions comes from a part. | 56.9 s |
| merged branch | The client compares the sources with the last snapshot and ends before the server. | the start of the client |

### Case 3: an edit of the body of one function in the lowest package

This is the case that the goal is about.

**Stock Julia**

| step | process | reads | writes | time |
|---|---|---|---|---|
| 1 | writer of GenLow | sources of GenLow | GenLow file pair | about 0.9 s |
| 2 | writer of GenMid | sources of GenMid, GenLow file | GenMid file pair | about 1.1 s |
| 3 | writer of GenApp | sources of GenApp, both files | GenApp file pair | about 1.1 s |
| | package files ready | | | 3.82 s |
| 4 | PackageCompiler: trace, image process, linker | all sources, the base image | the app folder | 72.2 s |

**CompilerServer.jl today, with the writers only**

| step | process | reads | writes | time |
|---|---|---|---|---|
| 1 to 3 | the same 3 writers; the provider gives each the parts that hold | sources, package files, the store | 3 file pairs, 21 new parts | 3.94 s |
| 4 | executable, pass 1: the image process makes 22 new parts | all sources, the store | the parts, an image | about 55 s |
| 5 | executable, pass 2: the image process only takes parts | all sources, the store | the app folder | about 55 s |
| | executable ready | | | 110.3 s |

**CompilerServer.jl today, with the loaded process before the writers**
(the measure script; the picture of 8.5)

| step | process | what happens | time |
|---|---|---|---|
| 1 | loaded process | diff, classify | 0.05 s |
| 2 | fork 1 | the trial: evaluates the 97 expressions that can depend on an edit, compares the results | 2.1 s |
| 3 | loaded process | evaluates 25 expressions | 0.30 s |
| 4 | fork 2 | checks the load order | 0.3 s |
| 5 | loaded process | runs the workload; the JIT compiles the cone | 0.4 s |
| 6 | loaded process | the provider gets all 7,168 functions; 636 new parts, of which 576 serve no build | 2 to 2.7 s |
| 7 | 3 writers | as above, but they make 2 new parts and not 21 | 2.6 to 3.9 s |
| 8 | executable build | as above | 57 to 110 s |

**The merged branch**: the table of 7.4. About 2.5 s for a small app in the
overlay form, 9 to 12 s for a large application.

### Case 4: a new worktree of the same commit (an agent)

| system | what runs | time |
|---|---|---|
| stock | 3 writers with all stages: a package file names the path of its sources | 4.72 s |
| CompilerServer.jl | 3 writers; each function comes from a part of the shared store | 4.43 s, CPU time 4.49 s (stock 8.34 s) |
| merged branch | a whole build: a store belongs to one checkout | minutes |

With 8 agents at the same time, CompilerServer.jl does 3,129 cycles in one
hour and stock does 2,042.

## 10. What runs again after an edit: the systems side by side

The edit is the body of one function. Each cell says how much of the stage
runs again.

| stage | stock Julia | CompilerServer.jl, writers | CompilerServer.jl, loaded process | merged branch |
|---|---|---|---|---|
| 1 start processes | 3 writers; 3 more for the executable | the same | 2 forks with no load, then the writers | 1 client; the server stays |
| 2 load dependencies | each writer | each writer | none in the loaded process; each writer | none |
| 3 evaluate source | all code of 3 packages | all code of 3 packages | **only the changed expressions**; the trial evaluates the 97 that can depend on an edit; the writers evaluate all | **only the changed expressions** |
| 4 workload | each writer | each writer | once, and again in each writer | none: the statements are looked up |
| 5 inference | all functions | all functions | **the cone**, and all functions again in each writer | **the cone** |
| 6 LLVM | all functions | **only the new parts** (12 to 21) | the cone, 2 times: the JIT, then the parts | **the cone** |
| 7 serialize, link | 3 package files; the whole image | the same | the same | the whole heap (3.4 s) and a link; in the overlay form only the changes |
| seconds to the package files | 3.8 | 3.9 | 8 to 10 | no package files |
| seconds to the executable | 72 | 57 to 110 | 65 to 120 | 2.5 (small app) to 12 (large app) |

How to read it:

- Stock Julia does all stages again, for each package above the edit.
- The writers with parts remove stage 6 and nothing more. Stage 6 is a
  quarter of a package writer and a third of an executable build.
- The loaded process removes the stages 3 and 5 for itself. But its results
  stay in its memory, and the writers do those stages again.
- The merged branch removes the stages 1 to 6 for all code outside the cone,
  because **the process that knows the program is the process that writes the
  product**. That is the one property that CompilerServer.jl does not have.

## 11. The gap and the decisions

### 11.1 The gap

| stage of the cycle | target | today |
|---|---|---|
| apply the edit | under 0.5 s | about 3 s on a busy machine: the trial 2.1 s, the check of the load order 0.3 s, its own work 0.3 s (before the fork: about 8 s) |
| run the workload again | under 0.5 s | 0.4 s |
| make the parts of the cone | under 0.5 s | 2 to 2.7 s |
| write the package files | under 1 s | 2.6 to 3.9 s |
| write the executable | 1 to 3 s | by a fork of the loaded process: 1.7 s prepare, 10.2 s save, 3.8 s link; by the writer way: 57 to 112 s |

### 11.2 Work that needs no decision

The loaded process gives the provider only the code that is new since its
last call: 827 functions after an edit of a body, and not all 7,168. Measured
(`bench/reactive.jl`, CPU time, because the machine was busy): a call with no
new code costs 0.08 s and not 2.7 s. After an edit of a body the gain is
small, about 6.3 s against about 8 s, because most of the cost is the 680 new
parts of 11.5. So this row needs decision 3 to go under 0.5 s.

### 11.3 Decision 1: who writes the product, and which shape it has

The property of 10 says what is missing: the loaded process knows the program,
and a writer process writes the product. A product in seconds needs one of
these:

- a product that a writer can write fast, because it is small, or
- a way to write the product from what the loaded process knows.

![Three shapes of the binary](diagrams/shapes.svg)

| | shape 1: base image + package files | shape 2: one image, linked from parts | shape 3: image of the first build + a file of changes |
|---|---|---|---|
| what an edit writes | the package files of the edited package and of those above it | the whole image, 200 MB | one small file |
| who writes it | today: a writer for each stale package. Later: a link from parts and definitions, with no writer. | a new linker of CompilerServer.jl, which must also write the heap of all objects | the loaded process |
| the start of the binary | 133 ms here (measured on a busy machine). It grows with the count of the packages. | 78 ms | 0 to 15 ms more than with the image alone (measured by the gate) |
| is the product what a whole build gives? | yes, file by file | yes | no: the image keeps the old code until the next whole build |
| serves the package binaries too | yes, it is the same mechanism | no | no |
| what must be built | faster package files: no inference in a writer (records), then the link | definitions as parts, and a writer of the image format of Julia in our package: the largest work | built: `src/changes.jl`, with one change of Julia (see below) |
| nearest to | stock Julia | the plan of 2026-11-20 ("a product is a link of parts") | the merged branch |
| time for an edit, when built (my estimate, not measured) | 1 to 3 s for the small project; for a large project, the cascade needs the link | some seconds: the write and the link of 200 MB | measured: 0.6 to 1.8 s, of which the apply is 0.3 to 1.1 s |

The shapes do not exclude each other (the owner, 2026-11-23: "all shapes
should be possible like in merged branch"). In the merged branch the form of
the image is a setting of the build: whole, by pages, or as an overlay. Here
too, the three shapes are three writers behind one front: the loaded process
that applies the edit and makes the parts of the cone. So the decision is only
the order in which the writers are built.

**The first writer, measured (2026-11-23): a fork of the loaded process writes
shape 2.** The loaded process runs in the output mode of an image build. For a
save it forks, and the fork calls the image writer of stock Julia
(`bench/fork_image.jl`). The process that knows the program is then the
process that writes the product, as in the merged branch.

| | value |
|---|---|
| the executable with such an image, no edit and after an edit | the output of its sources |
| a save | 59.5 to 68.6 s on a busy machine |
| of that: before the write (the fork infers each of the 36,700 functions again, and the provider checks each record again) | 50.6 to 59.2 s |
| of that: the heap and the objects | 8.9 to 9.4 s |
| the link | 3.8 s |

So it works with no change of Julia, and in this first form it is not faster.
The 50 to 59 s are work for code that did not change.

**The same with prepared answers (the probe of 2026-11-23).** The image writer
calls two functions before it writes: the driver of the build, which selects
and infers the code, and the provider. Stock Julia lets a process put its own
function in place of the driver. So the loaded process does the work of both
(`prepare!`) and keeps the two answers, and its fork gets them with no work: a
fork has the memory of its parent. No change of Julia.

| step (a quiet machine) | time |
|---|---|
| a save where the fork does the whole work | 62.0 s |
| a save with prepared answers, no edit | 9.96 s |
| a save with prepared answers, after an edit | 13.1 s |
| the link | 3.6 to 3.8 s |

The executable gives the output of its sources in each case. The 10 to 13 s
and the link are the floor of one image for all. Under that floor are only
the shapes 1 and 3.

**The prepare step with work only for new code (2026-11-23).** The first
prepare of a loaded process does the whole work once (39 s and 9 s). After
that, Julia tells which code is new: it makes a new code instance for each
function whose code an edit made invalid. So the loaded process infers only
those functions, and the provider checks and makes only their parts.

| step after an edit (a quiet machine) | time |
|---|---|
| apply | 2.6 s |
| workload and statements again | 1.3 s |
| prepare | 1.7 s |
| save in a fork | 10.2 s |
| link | 3.8 s |
| from the edit to the executable | 19.6 s |

The writer way takes 57.6 s when no part is new and 112.4 s with a new part;
stock Julia takes 73 to 80 s. The mechanism is in the package (`src/image.jl`:
`ImageWriter`, `image_prepare!`, `image_save`). `test/gates/fork_image.jl` runs
the whole sequence and compares the output of the executable with the
reference of its sources, with no edit and after an edit.

What the time is now: 14 of the 19.6 s are the save and the link of one image
of 200 MB. An edit of one function still writes all of it.

**The second writer (2026-11-23): shape 3, the file of changes.** The binary
keeps the image of its first build, and it loads a small package file with the
changed code when it starts (`src/changes.jl`).

![The file of changes](diagrams/changes-file.svg)

- **The first image** is the image of a loaded process (the first writer). It
  holds the program and CompilerServer.jl. A base folder beside the build
  holds a copy of the sources of the image.
- **An edit** starts a new process from that image, by a hard link of the
  image: that name has no file of changes beside it. (Julia names its image by
  the real path, so a symbolic link does not hide the file of the build
  before.) The process has the program with no load. It applies the sources of
  now against the copy, as the server applies an edit, with its trial in a
  fork. It compiles again each specialization whose machine code of the image
  is invalid now, by its signature; no workload runs. Then it selects what its
  session changed against the image, and it exits: Julia writes a package file
  of one module, `Changes`, in the format of stock Julia.
- **The file** holds the new methods of the program, the new code instances
  with their machine code, and data: the deleted methods, the names with a new
  meaning and their values, the removed names, the new used modules, the names
  that a module shows in another way, the new places of the methods that an
  edit moved, the new docstrings, and the docstrings that left. It always
  holds all changes since the first image, because each process starts from
  the first image.
- **An `export`, `using` or `import` line** changes data of its module, not
  code. The process looks at the modules of the program before the apply and
  after it (`changes_look`): the modules that each module uses, and each name
  that a module exports or marks as public. What differs goes into the file,
  and the install does it again: it adds each used module, and it shows each
  name as its module shows it now. A name that a `using` with names or an
  `import` binds is a name with a new meaning, as a constant is. No list of
  the names of a module holds a name of a `using` line with names, unless it
  also holds each name that each used module exports. So the apply tells the
  session each `using` and `import` line that it evaluates
  (`changes_record_imports!`), and the selection takes the names of those
  lines.
- **A name that code reads through a used module** has a meaning that Julia
  computes when code first asks for it, with the world of the newest `using`
  of its module as its first world. In the program, that `using` can be one
  that the install added, and the stock check then refuses the code of the
  file that reads the name. So the file lists each such name of its code
  (`changes_settled`: the names in the sources of its methods and the binding
  edges of its code instances). The install asks for each one after its other
  work and gives the meaning the world of the images, as it does for a name
  with a new meaning. The list also holds a name that no code asked for in
  the session: the program compiles a method with no code in the file at its
  first call, and the stock check of a new method asks for each name of its
  source.
- **A docstring** is data in the store of its module, not code: the doc macro
  of Julia puts it there when the definition is evaluated. The selection takes
  each docstring of the program that no image holds, with its binding and its
  signature, and the install puts it into the store of its module in the
  program.
- **A global variable with a hidden name** stays out of the file. A macro
  expansion that assigns to a variable of its own at the top level makes a
  global with the name `#<number>#<name>`, and each expansion gets a new
  number. The doc macro makes one for each documented definition (`#1#val`).
  No source text can name such a global but the expansion that made it. A
  function that the same expansion defines can name it: the selection reads
  the source of each new method, and a hidden global that a method names goes
  to the whole image, as each other global variable does.
- **The program** finds the file in the folder `<image>.changes` when it starts
  (the start function of CompilerServer.jl, which the image holds). The stock
  loader restores it and makes its methods active. The install does again what
  the data lists. Then the stock check accepts the code of the file.

Measured by the gate `test/gates/changes.jl` (the small test project; the
second pass over the edits on one first image; wall time; 7 cores, and the
machine ran other work with a load average of 12 to 16). The first build,
once, measured on a quiet machine with 8 cores: the normal build 161 s, then
the loaded process 64 s and the link 3 s.

| edit | from the start of the process to the linked file | of that: the apply | compile again | the file |
|---|---|---|---|---|
| a comment | 0.32 s (nothing changed: no file) | 0.12 s |  |  |
| a new function | 0.57 s | 0.25 s | 0.04 s | 10 KB |
| lines that move | 0.64 s | 0.26 s | 0.04 s | 10 KB |
| a new method of a function of the package below | 0.68 s | 0.30 s | 0.06 s | 10 KB |
| the value of a constant | 0.73 s | 0.27 s | 0.07 s | 48 KB |
| the body of a function that callers inline | 0.80 s | 0.32 s | 0.08 s | 53 KB |
| the bottom of a chain of inlined functions | 0.91 s | 0.30 s | 0.10 s | 64 KB |
| the body of a leaf function | 1.02 s | 0.32 s | 0.15 s | 79 KB |
| a file with a new name | 1.26 s | 0.94 s | 0.04 s | 10 KB |
| the type of a field of a struct | 1.41 s | 0.71 s | 0.14 s | 95 KB |
| two edits (a leaf function and a new function) | 1.02 s | 0.34 s | 0.13 s | 79 KB |

- For each edit the executable gives the output of a session from the edited
  sources, and it compiles no function of the project when it runs.
- The docstrings of the project in a process with the image and the file are
  those of a session from the edited sources, for each edit. Two more edits of
  the gate concern a docstring (the medium test project, the second pass,
  wall time from the start of the process to the written file): a new
  function with a docstring 0.49 s, and a new text of the docstring of a
  struct 0.79 s.
- A run of the executable takes 0.56 to 0.58 s with a file, and 0.561 s with
  the first image alone (on the quiet machine). Its stack trace is that of the
  edited sources, also after an edit that moves lines.
- The whole image for the same edits takes 19.6 to 21.0 s (the first writer).

An `export`, `using` or `import` edit (2026-11-26; before, each one went to
the whole image). The gate has four cases, each with a call by the short name
in a function that the workload runs. Measured on the medium test project
(433 candidates, 325 with a record), wall time from the start of the process
to the linked file:

| edit | time | candidates that the trial compares |
|---|---|---|
| a new exported function in one package, a `using M: name` and a call in the package above | 1.69 s | 1 |
| the same with a `using M` of the whole module | 1.46 s | 1 |
| a new function, an `import M: name`, a new method by the short name, and calls | 1.39 s | 1 |
| an `export` of a function of the first build | 0.76 s | 1 |

For each one the executable gives the output of its sources and compiles no
function of the project, and the exports, the used modules and the imported
names of each module of the program are those of a session from the edited
sources. Each case also defines a function that reads the name and that no
build compiles; the gate calls it in the program, which then compiles it and
asks the module for the name. A fifth case binds a name of the first build by
another name (`using M: a as b`) for such a function alone. With the three
checks of the trial, no candidate that a rule left out differs. Ten more
cases are tests of a small package (`test/packages/ChangesApp`), for the
forms that need an export or an import in the first image: a used module that
comes, an export and a public name that come, an export and an import that
leave, an import with another name, a new value of an exported constant that
another module reads through its used module, and three cases with a new
function that the program compiles.

Measured on projectured by the command (2026-11-26; 2,565 candidates; a job
of 6 cores; wall times). The fast edits are of one run on a machine with a
load average of 10 to 22; the two export edits are of earlier runs on a
busier machine, and each one is the time of a whole image:

| edit | way | time | candidates that the trial evaluates, of 2,468 |
|---|---|---|---|
| a new body of a kernel function, two calls of the same run | a file of changes | 7.3 s and 9.3 s | 1 |
| a `using ..ClockModule` of a whole module, and a new function that calls an exported name | a file of changes | 9.0 s | 15 |
| a `using ..ClockModule: name`, and a new function that calls the name | a file of changes | 8.2 s | 15 |
| an `import ..ClockModule: name`, a new method by that name, and a call | a file of changes | 7.6 s | 15 |
| a new exported function, with a `using` of its name in another module | the whole image | 1,289.8 s (load average up to 42) | |
| a name that leaves an export line | the whole image, after a refusal | 2,031.0 s (load average 46 to 67) | |

For each of the three `using` and `import` edits, a process with the image
and the file gives the value of the new function, which the program compiles
at that call, and the checks of the stored results and of the record give no
miss (33.6 to 43.0 s with the checks). The two export edits take the whole
image because projectured exports the names of its modules by statements
(the limit "A statement that exports the names that it lists" below). An
earlier run of the `using` edit with a name gave a program without the name:
that fault and one more showed only in a function that the program compiles
(the names of a `using` line, and the settled names of a method with no code
in the file), and both are corrected, with tests and gate cases.

What the time is, for the edit of the body of a leaf function (1.02 s): the
apply 0.32 s, of which the trial in its copy takes 0.09 s; the compile of the
invalid code 0.15 s; the selection 0.04 s; the start of the process from the
image and the write of the file at its exit about 0.5 s (not split by a
measure). Before the rule of the reach (below), the apply was 50 to 60 % of a
build, and it grew with the project.

Two rules of the apply made it 2 to 3 times slower before 2026-11-24 (0.6 to
5.4 s for the same edits, and files of 140 to 315 KB):

- **Each generated function after the edit was evaluated again**, because its
  generator can run code that the edit changed (24 functions here, for each
  edit). Now the trial runs each generator in the world of now, for each
  specialization that the function has, and compares the body with the one of
  before the edit. Only a function whose body differs is evaluated again.
- **The copy of the process that does the trial compiled each closure of each
  evaluation**: a top-level expression makes new closure types at each
  evaluation (240 compiles, 1.2 s for each build). The copy evaluates only to
  compare, so it now runs code that has no machine code in the interpreter.

- **Each evaluation of the trial that defined a method walked the whole
  method table** to find its methods: 9 ms with the 35,000 methods of the
  medium test project, for each initializer that holds a closure. Now the
  initializers of the candidates up to the next change are evaluated first,
  and one walk finds the methods of all of them (`RC_WAITING`). The
  comparison of all 433 candidates of the medium project takes 1.4 s (before:
  3.1 s), and the copy runs 14 functions of the package in the interpreter
  (before: 33).
- **The print of an expansion** was the print of a value, which numbers each
  object that it reads. It is one hash for each expression now
  (`rc_code_print`).

**A call that an expansion runs is compared too** (2026-11-24). The trial
compares a candidate that expands a macro by its expansion. An equal expansion
gives equal definitions, but an expansion can also run a call when it is
evaluated: the value of a constant, or a call at its top level
(`rc_expansion_calls!`). The trial evaluates each such expression alone and
compares its value. On projectured 754 of the 2,171 macro candidates have one:
`@document` gives each struct a constant whose type holds a call of a function
of types. An edit that made that function answer `Float32` for `Float64` was
not seen before; now the trial finds the 4 candidates that differ.

**The trial compares only the candidates that the edit can reach**
(2026-11-24, `src/reach.jl`). Before, the trial evaluated each candidate that
came after the first change in the load order, so its time grew with the
project. The rule works with the names of the source, as the ledger does:

| word | meaning |
|---|---|
| an item names | each symbol of its text |
| an item gives | its own name, and the name of each method that the program holds for it (a macro or an `eval` gives methods that the text does not show); a method of a function of another package gives the tracked types of its signature, and not the name of the function |
| a name is touched | a changed, new or removed item gives it; or an item that names a touched name gives it |
| an evaluation reads | the macros that the item calls and the names of its signature, fields or initializer; each name of its text for a statement and for a generated method |
| a candidate is reached | its evaluation reads a touched name |

Example: the edit changes the body of `leaf1`. The name `leaf1` is touched. The
functions that call `leaf1` give their names, then their callers, and so on
(302 names in the medium test project). One candidate of 433 reads one of
them: a constant whose initializer holds a closure that calls `leaf1`. The
trial evaluates that candidate, and no other.

Measured on the medium test project (433 candidates), with the rule and with
each candidate (the check of the rule) in turn on one first image, two passes
of each. Wall time from the start of the process to the linked file, and in
parentheses the apply; 7 cores, load average of the machine 14 to 16:

| edit | candidates that the rule reaches | with the rule | with each candidate |
|---|---|---|---|
| a new function | 0 | 0.78, 0.80 s (0.40, 0.40 s) | 4.19, 4.00 s (3.80, 3.61 s) |
| lines that move | 0 | 0.81, 0.83 s (0.41, 0.43 s) | 0.87, 0.90 s (0.48, 0.50 s) |
| a new method of a function of the package below | 1 | 0.83, 0.83 s (0.44, 0.44 s) | 2.30, 2.38 s (1.88, 1.99 s) |
| the value of a constant | 1 | 0.95, 0.99 s (0.44, 0.46 s) | 5.85, 5.13 s (5.33, 4.60 s) |
| the body of a function that callers inline | 1 | 1.14, 1.14 s (0.53, 0.55 s) | 6.12, 6.39 s (5.54, 5.80 s) |
| the bottom of a chain of inlined functions | 1 | 1.84, 1.78 s (0.51, 0.50 s) | 6.89, 7.18 s (5.38, 5.88 s) |
| the body of a leaf function | 1 | 1.95, 2.07 s (0.54, 0.56 s) | 5.50, 6.41 s (4.24, 5.10 s) |
| the type of a field of a struct | 7 | 2.36, 2.23 s (1.05, 0.97 s) | 6.24, 6.21 s (4.86, 4.88 s) |
| a file with a new name | each one: the `include` line changes | 4.14, 4.26 s (3.75, 3.88 s) | 4.32, 3.99 s (3.92, 3.59 s) |

With the rule, the trial takes 0.11 to 0.37 s (with each candidate: 1.6 to
5.4 s). What is left of a build of a body edit (about 1.9 s): the start of the
process and the write of the file at its exit 0.9 s, the apply 0.5 s, the
compile of the invalid code 0.3 s.

Names do not bound each evaluation. The rule takes more in these cases:

- **A method of a function of another package** (`Base.show(io, x::T)`), a
  constructor, and a method of a callable object have callers that do not name
  them. Such a method gives the tracked types of its signature: a caller has
  its value from an item that names the type. When the signature holds no
  tracked type, each candidate is reached, as with no rule.
- **A function that looks a name up when it runs** (`eval`, `getfield`,
  `names`, `methods`, `isdefined`, and the others of `RC_LOOKUP_NAMES`): a
  candidate that can run one, through any chain of items, is reached with each
  edit. So is each `eval` statement.
- **A change that is no plain definition**: an `include`, a module, a
  statement with a macro or an `eval`. Each candidate is reached.
- **An `export`, `using` or `import` line** changes how names resolve. It
  touches the names of the line, and for a `using` of a whole module the names
  that the module shows (`rc_reach_line_names`). When the program does not
  hold that module, each candidate is reached.
- **What the evaluation of a change gives, and its text does not show.** The
  trial looks at each change that it evaluates: the methods that the
  evaluation defined, the constants that it bound, and the globals that its
  code can write (a global that is no constant, or a constant whose value has a
  part that can change). When one of these names is not touched, the trial
  ends, and it runs again with each candidate.

What the rule does not see: a value that code of another package holds and
gives back with no name of the tracked sources. The rule for the candidates
has the same limit: an initializer with no tracked name is no candidate.

The check of the rule is an option of the apply (`RC_REACH_CHECK`; the option
`--check-reach` of the process of the changes). With it, the trial compares
each candidate as before, and it reports each candidate that differs and that
the rule left out. The gate of the 55 edit cases, the hazard gate and the gate
of the file of changes run with it, and they fail on such a report.

**Measured on projectured** (2026-11-24, as a measure only; the sources of
`main`, Julia 1.15-DEV, 6 to 7 cores, a busy machine). The binary package
loads 194 modules; 924 source files with 263,644 lines are tracked, and the
trial has 2,565 candidates.

| stage | wall time | memory |
|---|---|---|
| the stock build of the executable (PackageCompiler, one pass) | 1,007 s | largest process 16.2 GB |
| the normal build with parts (two passes, 75,238 parts) | 2,025 s | largest process 14.0 GB |
| the loaded process and the first image (148,683 functions) | 1,394 s; the link 14 s | resident 11.5 GB; 25.7 GB with the fork |
| a file of changes for an edit of a function body | 26 to 46 s | 4 to 6 GB |
| a file of changes for a new comment line | 5.5 s | 1.1 GB |

- The chain works: the executable with the first image and the file prints
  the edited text.
- The trial compares 1,253 to 2,520 candidates at 10 to 15 ms each. The rule
  of the reach gives no gain there: 2,502 candidates can reach a function that
  looks a name up when it runs (the kernel reads fields with
  `getfield(x, :name)`).
- At the time of the measure, each edit of a definition with a docstring
  answered "whole image": the doc macro of Julia makes a hidden global
  (`#1#val`) at each evaluation, and the selection took it for a global
  variable. The two times above are with this point changed in the process.
  Since 2026-11-24 the file leaves that global out and carries the docstring.
- Measured again on 2026-11-24 at 23:05, with the three changes of the trial
  and the docstrings in the file, and with no change in the process (7 cores,
  load average 2.5 to 4): the normal build 1,755 s, the loaded process 1,120 s
  (the first prepare 1,007 s), the link 12 s. A file of changes for the body
  of a kernel function that has a docstring: 30.8 s from the start of the
  process to the written file, with a peak of 4.0 GB resident. A new comment
  line: 4.2 s. The trial takes 25.5 of the 30.8 s: it compares 2,468
  candidates, in 11.7 s for the prints of before the edit and 13.3 s for the
  evaluation of the edit and the prints of after it.
- The loaded process needs the package files of the packages that are not
  tracked before it starts, with its flags: a process in the output mode of an
  image loads a package with no such file from its source and runs no
  `__init__`. The script of the measure made them (41 s).
- Projectured itself needed a change for Julia 1.15: `Type{T}` is no `DataType`
  there, and six functions that read a method table by that test answered
  empty lists. The change is on its `main` since 2026-11-24.
- No rule that follows names or calls bounds the candidates of a program of
  this size: from one function, "who can call it" reaches 2,517 of the 2,565
  candidates, because functions with hundreds of methods join the program into
  one group. So the count that the trial compares is the count of the
  candidates after the edit in the load order: 150 for an edit in the git
  domain (the apply takes 5 s), 1,264 for the platform (19 s), 2,520 for the
  kernel (33 s). These times are of a loaded process with no image, after the
  three changes of the trial of 2026-11-24.

**The trial takes the results of the image** (2026-11-25, `rc_results!`,
`changes_results`). The first half of a trial evaluates each candidate in the
program of before the edit. A process of the changes starts from the first
image and applies each change since that image, so the program of before the
edit is the program of the image, for each edit. The result of a candidate
there is a property of the image. One process from the image computes it one
time, and each trial reads it:

1. After the link of a first image, the command starts the results process
   from that image (`executable_results!`). A copy of it evaluates each
   candidate as the first half of a trial does, and the process writes one line
   for each into the file `results.txt` of the base folder: the key of the
   form, the print of its expansion, the print of its value.
2. The process of the changes reads the file (`RC_STORED`). Its trial takes the
   result of each candidate whose key the file holds, and it evaluates the
   candidate only after the changes.

No process stays between the edits: the file is the state.

| word | meaning |
|---|---|
| the key of a form | a hash of its file, its module path, what the trial compares of it, and its parsed expression with the lines counted from its first line (`rc_form_keys`). Lines above a form do not change its key. |
| the number of an object | A print names a module, a type name and a method by a number. An object of the system image has its place in the image as its number: its distance from the module `Core`. So each process from one image gives one print for one result. An object that the process made has a number of the process (`rc_identity`). |
| the state of the results | An `eval` statement can do more in the whole program than at its load. The results process runs each statement one time before the prints, and a trial that takes results runs each statement that the edit left as it is one time too. |

A candidate with no result in the file is computed as before: a form in a file
with a new name, a form with another line inside it, two forms of one text in
one file, and each form when the base folder has no file (a results process
that failed stops no build). A generated function has no result in the file:
its part of the trial runs its generators for the specializations of the
process.

The check of the stored results is an option of the process of the changes
(`--check-stored`, `RC_STORED_CHECK`): the trial computes each result that the
file holds, and it reports each one that differs ("STORED MISS"). The two
gates run with it, and they fail on such a report.

Measured on the medium test project (433 candidates, 325 results in the file:
the other 108 are generated functions; the results process takes 0.6 to 0.9
s, of which the evaluations 0.4 to 0.5 s). The first half of the trial, in
the process of the changes, 6 cores of a machine with other work:

| edit | candidates compared | first half with the file | first half with no file |
|---|---|---|---|
| a file with a new name (the rule of the reach takes each candidate after it) | 289, of which 217 from the file | 0.01 s | 0.25 s |
| the type of a field of a struct | 7 | 0.00 s | 0.03 s |
| each other edit of the gate (the rule reaches 0 or 1 candidate) | 0 or 1 | 0.00 s | 0.00 s |
| each candidate, with the check of the rule of the reach and of the stored results | 433 | 0.35 to 0.40 s (each one computed too) | |

No stored result differs from the result in the process of the changes, in 14
cases with each candidate compared.

Measured on projectured (2026-11-25; 2,565 candidates, and the file holds a
result for each; five calls of the command as in the measure of the command
below, in a job of 7 cores on a machine with other work; wall times; the
memory is the largest resident size of one process of the command):

| what | with the results of the image | before |
|---|---|---|
| the results process, one time for each image | 13.1 to 13.9 s, of which the evaluations 11.5 to 12.3 s; the file has 106 KB | |
| a small edit (a new body of a kernel function), the command | 17.9 s and 18.1 s | 31.5 s and 32.0 s |
| the process of the changes of that edit | 16.8 s: the apply 14.7 s, of which the trial 12.4 s | 31.4 s: the apply 28.2 s, of which the trial 25.9 s |
| the first half of that trial (2,468 candidates compared, each one from the file) | 0.9 s | 11.9 s |
| the second half of that trial | 11.0 s | 13.4 s |
| the memory of that command | 2.7 GB | 4.0 GB |
| the same edit with the check of the stored results | 29.5 s; 0 of the 2,468 stored results differ | |
| the first build | 2,679.3 s, of which the results process 13.6 s | 2,768.6 s |
| the whole image (a new global variable) | 910.5 s, of which the results process 14.4 s | 937.2 s |

So no result of projectured depends on the process, and a store that keeps
only a result on which two processes agree is not necessary there. What is
left of a small edit is the second half of the trial: 11.0 of the 17.9 s.

The limit: a result that depends on the process (its id, the time, a random
number) is not the same in the results process and in the process of the
changes. The trial then takes the candidate as one that differs, at each edit,
and the apply evaluates it again. The check reports such a form.

**The trial spares a form by the record of what it used** (2026-11-25,
`src/record.jl`). With the results of the image, the second half of the trial
is what is left: each candidate that the rule of the reach can not leave out
is evaluated after the changes. The rule works from the names of the source
text, and on a large program it leaves out almost nothing: 2,468 of 2,565
candidates on projectured stay. A record bounds the trial from what happened:
for each candidate, what its evaluation used in the program of the image. A
candidate whose record holds nothing that the edit touched has the result of
the image, with no evaluation.

Two sources give the things that an evaluation depends on:

| source | what | who keeps it |
|---|---|---|
| compiled code | what it calls and reads with no decision of the runtime: the edges of a code instance | Julia. It marks compiled code invalid after a change of an edge, also through callers. A process from the image has the code of the image with its back edges, so the trial reads that mark (`max_world`). |
| the runtime | the method instance of a dynamic call, of a macro call and of `invoke`; the instance whose code runs for an instance with no code; the binding that the interpreter reads or that code finds by its name; the names of a module; the methods of a function that a query reads | Change 26 of Julia. While a process sets a holder (`jl_set_use_record`), the runtime puts each such object into its table. |

Stock Julia 1.15-DEV has no record of the second kind, by a probe:

| part | stock Julia | probe |
|---|---|---|
| a dynamic call | The dispatch trace (`jl_force_trace_dispatch_enable`) marks the method instance of a callee one time for the process, and only when the lookup misses each cache. | Of 1,002 calls at one call site that ran before, 0 are marked. |
| a macro call by the runtime | `jl_invoke_julia_macro` looks the method up with `for_call = 0`, and the trace marks only a lookup for a call. | Medium test project: 0 of the 108 macros that the candidates expand are marked. |
| a global that the interpreter reads, a query of a method table | No record. | |

How the record is made and used:

1. The results process (`rc_image_results`) starts the record before its
   copy, and the record is on to the end of the copy. For the evaluation of
   each candidate (its expansion and its initializer, `rc_candidate_start`) the
   runtime fills a table of its own. A copy runs a method with no machine code
   in the interpreter, so such a method records its calls one by one.
2. The process writes the file `record.txt` beside `results.txt`: one line for
   each entry, and one line for each form with the numbers of its entries. An
   entry names an object of the image by its place, which each process from
   the image shares (`rc_image_place`).
3. The trial of an edit reads the file (`RC_RECORD`). It evaluates the changes
   in the load order, and after each change it touches entries
   (`rc_touch_methods!`, `rc_touch_changed!`). It spares a candidate whose
   record has no touched entry (`rc_is_spared!`).

| entry | object | touched when |
|---|---|---|
| `I` | a method instance of the image | a method that a change defined, replaced or removed has a signature that meets its types (`typeintersect`); or code of the instance that was valid before the changes has an end now |
| `M` | a method: the instance of the call is one that the results process made | the same test with the signature of the method |
| `B`, `N` | a binding of the image, or a binding by its module and its name (code asked for a name that the module does not bind) | its meaning of before the changes has an end: its partition ended, and the partition of now has another kind or another value. A partition that only shows the name in another way (an export that comes or leaves) keeps the meaning. |
| `E` | a module whose names code listed | a print of what a list of its names shows differs: the count of its names, each name that it exports or marks as public, and the count of the modules that it uses |
| `F`, `C` | the type of a function whose methods a query read (`methods`, `hasmethod`, `which`, `applicable`, type inference); a type whose constructors a query read | a changed method is a method of such a function; or code of a method of the function has an end now |
| `U` | one entry, which some forms share: the evaluation used what type inference of the results process found, and no other entry bounds it | an `F` or `C` entry of any record is touched; or a change defines a function that had no method; or a change is an `export`, `using` or `import` line, or a name leaves by one (inference reads the meaning of a name with no entry) |

Type inference at run time gives code a type that a result can hold. A
comprehension asks inference for its element type each time it runs
(`Base._return_type` in `collect`). The record tells the call that the question
names (`rc_inference_question`). Inference keeps the code that it inferred for
the answer, so the entries of the question are those of that code
(`rc_question_entries!`): what it calls, the bindings that it reads, and its
queries. A copy of a process also compiles a function that the interpreter can
not run (a function with a `ccall`), with inference of its own. The entries of
such code come from its edges too.

An evaluation can run inference in another way, with an interpreter of its own
(`Base.infer_return_type`, `code_typed`). Inference takes what an earlier
inference of the process found, and the record does not see those queries. Only
such a form has the `U` entry. It stands for each query of the whole results
process, which is why the record is on between the forms too.

**What a change touches** (`rc_declares`, `rc_spare_change!`). An expression at
the top level declares, or it runs code. It declares when it is a method, a
macro, a type, a constant, a global, a module, a docstring, an `export`, a
`using` or an `import` line, and when it is a macro call that expands to only
such expressions. The trial looks at the expansion, so it needs no list of
macros.

| the change | what it touches |
|---|---|
| a method, a macro | the queries that its signature can answer, and the code that ended |
| a type, a constant, a module | its name, and for a type its constructors |
| an `export`, `using` or `import` line | the names that have another meaning now, and the list of the names of the module |
| any of these, when its evaluation wrote into another value | each entry that read that value |
| an expression that runs code (a loop, a call) | everything: the rule ends, and the trial evaluates each candidate |

**Values that change in place** (`src/values.jl`). A constant can run code that
writes into another value, as `const A = register!(TABLE)`. No method and no
name tells that. So the trial compares the print of each value of the program
that can change in place, before and after the evaluation of each change that
can write into one. A file of changes carries definitions and no such write, so
the apply refuses the edit, and the build loads the sources.

**The check of the load order reads the uses too** (`src/order.jl`). A changed
expression must give the same result at its own place, where nothing of after
it exists. A walk starts at what its evaluation used, and goes through the code
that ran. When it finds nothing that comes later, the result is that of its
place. When it finds something, the check takes only those things out of the
program and evaluates again, until no new one comes. An evaluation that throws,
and a Julia with no record of uses, take the long way: each later method leaves
the program, one by one.

**An old method leaves before an expression of the edited sources can call it**
(`rc_writes_again`, `rc_evaluate_next!`). In a load of the edited sources, an
expression sees no method of a text that left. So a method whose signature no
changed definition writes again leaves with the removals, before the first
evaluation. Each other old method leaves after the last change that names it. A
changed definition that comes after an expression now, and came before it,
makes that expression a moved one: the check of the load order decides about its
result.

**A holder keeps the records true** (`src/holder.jl`). One edit ends the records
of the forms that it touched, and the next edit needs them. So after the load of
a file of changes, a fork of the holder evaluates only the forms with no record
(the request `record`), and the holder takes the answer. An edit that comes
before the fork ended evaluates these forms itself. The holder also keeps the
parses of its sources, so a child parses only the files that the edit changed.
The file of changes carries the docstring of a module, and the new place of each
docstring that moved.

Measured on projectured (2026-12-16; a job of 8 cores, two runs; the edits are
those of [the study of the tree](../study/one-server/holder-tree/README.md);
1,972 candidates):

| edit | the apply | the apply before these rules |
|---|---|---|
| the first edit of a holder, 3 methods | 1.5 to 1.7 s | 9.7 s |
| a medium edit, after the first one | 1.6 s | 17.5 s |
| a second first edit, with methods that more forms use | 2.3 to 2.4 s | 21.4 s |
| a large edit, after that one | 3.5 to 3.6 s | 165.2 s |

In the last one, the check of the load order had 134 s. The same small edit
takes 7.7 s for the whole work of the child as the first edit of a holder, and
7.9 s after ten commits.

A form is open when its record does not bound its evaluation; the trial then
evaluates it as with no record:

| reason | the form |
|---|---|
| `thunk` | ran a top-level expression that Julia compiled |
| `compiled` | ran code that the process compiled before the record started |
| `docs` | read a docstring, which a definition writes into a table of its module |
| `noplace` | used a thing of the program that the image does not hold |

A method, a closure type and a binding that the evaluation itself made are
parts of the form, and they get no entry.

The check of the record is an option of the process of the changes
(`--check-record`, `RC_RECORD_CHECK`): the trial evaluates each spared
candidate too, and it reports each one that differs ("RECORD MISS"). The check
of the load order then also takes its long way. The two gates run with the
option, and they fail on such a report.

The record does not see: a callback that C code calls through a pointer of
`@cfunction`; a write of the evaluation of a changed definition into a value of
another package; the line of a method that a form reads by reflection.

Measured on the medium test project (433 candidates, 325 forms with a result
and a record, 0 open; the results process takes 0.9 to 1.1 s with the record,
0.6 to 0.9 s before). The gate of the file of changes passes in four passes of
15 edit cases, and no spared candidate differs. The rule of the reach leaves
0 or 1 candidate for most of these edits, so the pass that compares each
candidate shows what the record does:

| edit | candidates that the record spares, of 325 with a record | entries touched |
|---|---|---|
| the body of a leaf function; the body of a function that callers inline; the bottom of a chain of inlined functions | 325 | 0 |
| the body of a macro | 322 | 2: the forms that call the macro are evaluated |
| a new function | 73 | 1: the `U` entry, so the 252 forms with inference are evaluated |

Measured on projectured with the first version of the record, which had no
walk over the edges of compiled code and no entry for a keyword query
(2026-11-25; 2,565 candidates; the command as in the measure of the command
below, in a job of 6 cores on a machine with other work; wall times):

| what | with the record | before (the results of the image only) |
|---|---|---|
| the results process, one time for each image | 26.8 s, of which the evaluations 24.4 s; the record file has 2.3 MB (16,282 entries; a form has 111 in the median) | 13.1 s, of which the evaluations 11.5 s |
| forms with a record, and open forms | 1,816, and 749 open | |
| a small edit (a new body of a kernel function), the command | 13.5 s | 17.9 s |
| the process of the changes of that edit | 12.4 s: the apply 10.2 s, of which the trial 7.8 s | 16.8 s: the apply 14.7 s, of which the trial 12.4 s |
| the second half of that trial | 6.4 s: 1,720 candidates spared, 748 evaluated | 11.0 s: 2,468 evaluated |
| the rule itself (the entries that the changes touched) | 0.3 s | |
| the memory of that command | 2.0 GB | 2.7 GB |
| the same edit with the checks of the stored results and of the record | 30.5 s; 0 stored results differ, and 0 spared candidates differ | |

The 749 open forms have one cause. Each of them has a docstring. Its
evaluation prints the warning "Replacing docs" of Julia, and the log code of
that warning (`IOContext(::IOBuffer, ::IOStream)`) was compiled when the
process started, by a warning of an `__init__` function, before the record
can start. The record now walks the edges of such code (`rc_code_entries`).
The same measure also showed that one function of Julia serves each call with
keywords, so a query entry by that function was touched by the end of the
code of any keyword method; the record now names the function of the call
(the `K` and `L` entries).

Measured on projectured with both corrections, by the command (2026-11-26;
2,565 candidates; a job of 6 cores with a cap of 29 GB, 6 image threads, on a
machine with other work; wall times):

| what | with the corrected record | first version | before the record |
|---|---|---|---|
| the first build | 1,677.5 s: the normal build 758.6 s, the loaded process 883.3 s, the link 12.4 s, the results process 22.0 s; the largest process has 15.5 GB resident | 1,673.9 s | |
| the results process, one time for each image | 21.4 s, of which the evaluations 19.4 s | 26.8 s | 13.1 s |
| forms with a record, and open forms | 2,565, and 0 open | 1,816, and 749 open | |
| the record file | 3.2 MB: 16,323 entries (B 13,707; I 1,791; N 408; M 232; E 139; F 40; C 4; K 1; U 1), 552,669 uses in all; a form has 71 to 6,610 entries, 121 in the median | 2.3 MB | |
| a new body of a kernel function that no form uses (`set_clock_time!`), the command | 6.8 s | 13.5 s | 17.9 s |
| the process of the changes of that edit | 5.7 s: the apply 4.0 s, of which the trial 1.6 s | 12.4 s | 16.8 s |
| the second half of that trial | 0.35 s: 2,467 of 2,468 candidates spared | 6.4 s: 1,720 spared | 11.0 s |
| the entries that this edit touched | 1: the names of the module of the function (the docstring of the definition makes a hidden name there), which 1 candidate lists | | |
| the largest process of that command | 1.2 GB | 2.0 GB | 2.7 GB |
| the same edit with the checks of the stored results and of the record | 31.5 s; 0 stored results differ, 0 spared candidates differ | 30.5 s | 29.5 s |

The same run, for an edit of a function that many forms use, and for an edit
that a file of changes does not carry:

| what | with the corrected record | before the record |
|---|---|---|
| a new body of `_is_method_signature`, which the macros of the cell structs call: the command | 15.9 s; the largest process has 2.9 GB resident | |
| the process of the changes of that edit | 14.9 s: the apply 13.3 s, of which the trial 11.0 s | |
| the second half of that trial | 9.5 s: 1,260 of 2,469 candidates spared, 1,209 evaluated; none differs | |
| the entries that this edit touched | 12: the two instances of the function (1,187 and 660 candidates hold them), the callers whose code of the image ended (a generator, two keyword methods), and the entry of type inference | |
| the same edit with the checks of the stored results and of the record | 32.7 s; 0 stored results differ, 0 spared candidates differ | |
| a new global variable and a function that reads it: the whole image | 929.0 s: the process of the changes 18.7 s, the loaded process 875.4 s, the link 12.6 s, the results process 21.2 s | 910.5 s |
| a new body of `set_clock_time!` after the whole image, the command | 6.6 s: 2,467 of 2,468 candidates spared | 18.1 s |

An edit of a function that the macros call when they expand evaluates each
form that used the function: that is the work that the edit needs. The
record of the whole image is that of a first image: 2,565 forms, 0 open.

The rule itself (the touch of the entries after each change) takes 0.3 to 0.5
s for 16,323 entries.

One more fault showed between the two measures and is corrected in change
26: while a record was on, a call site of the interpreter made a new cache
object at each call, and a copy of a process collects no garbage. The results
process took 11.2 GB and 28 s; with the correction it takes 2.6 GB and 22 s.


What it needs of Julia: one change, `jl_set_session_methods` (change 25). The
stock writer of a package file lists a method for the load only when no image
holds its module.

The limits:

- **An edit that the file does not carry** goes to the write of the whole
  image: a global variable that code can name, a new module, a docstring of a
  module, a top-level statement with a state. So do three forms of a `using`
  or `import` edit that the apply refuses: a `using` of a whole module that
  leaves (stock Julia can not take it back), a name that leaves while a used
  module exports the same name, and an import of a name that the module binds
  already. A `using` of a package that the image does not hold changes a
  project file, so it is a first build.
- **A statement that exports the names that it lists** (2026-11-26). A
  package can export the names of its modules by a statement: a loop over
  `names(M)` with an `export` of each one. projectured has such a statement
  in 47 files, and the application module of the generated test project has
  two. With no check of what the statement wrote, two edits then go to the
  whole image; the check of the written pages (section 11.6) carries the
  first one. A new export changes what the statement defines (the trial
  prints the names that the module of a statement shows), the apply evaluates
  the statement again, and a file does not carry a statement that gives
  another result: no look at the program finds what else it wrote. An export
  that leaves is refused: the evaluation of the statement again takes no
  export back, so its prints of now are those of before, and the module of
  the statement would keep the name. The trial refuses the edit at the first
  statement whose record holds a touched entry of the names of a module, and
  at each statement that the edit can reach when no record tells.
- **The docstrings after an apply** are those of a load of the edited sources
  (2026-11-25). A docstring records the file and the line of its expression,
  so the apply finds the docstrings of an expression by its place: those of an
  expression that the edit removes or replaces go, those of an expression
  that moves get the new line, and those of an expression that is evaluated
  again go before its evaluation makes them again. Two limits. A docstring
  that a macro of the project makes records the place of the macro, so it
  does not go with the expression that calls the macro. And the file of
  changes does not carry a new line of a docstring: the program has the line
  of the first image there.
- **The names.** After the install of a name, the loader writes two things that
  stock Julia does not write at that place: the first world of the new
  partition (the world of the images), and the mark that the replace put on
  the methods of the module. It also gives the code of the file the world
  after the install. This is correct for the program. A package file that the
  program loads later is checked as if the new names were in the first image.
- **The image keeps the old code** until the next whole build, and it holds
  CompilerServer.jl (246 MB against 201 MB).
- **A file belongs to one image.** The first build gives its image a token,
  and each file names the token of its image. The program refuses a file of
  another image before it restores it: the module ids of two images can be
  equal, and such a file names objects by their place in the other image.
- **The first image must come from a loaded process**: an image of the normal
  build does not hold CompilerServer.jl and the start function.
- **A process for each build.** It starts in 0.3 s, and it applies all edits
  since the first image each time. A server that stays would apply only the
  last edit; it needs the write in a fork, which is not built.

**One command for the executable (2026-11-25).** `executable_build` joins the
builders behind one front (`src/executable.jl`). It refuses no edit: when a
fast way can not carry an edit, the command takes the next way by itself, and
it answers the way that it took and the reason.

| way | when | what runs |
|---|---|---|
| the first build | no first image; or an input of the build changed (the manifest of the application, its preferences files, a project file of a tracked package, the workload, an option, Julia, this package) | the app folder with no image (the bundle functions of PackageCompiler), the package files of the packages that are not tracked, the loaded process, which writes the image itself, the link, the results of the image. No process of PackageCompiler loads the program: the loaded process infers it one time, and takes or makes the part of each function. |
| a file of changes | the process of the changes writes a file | the process, the link of the file, its place beside the image |
| nothing | the sources are those of the first image | the process; the image has no file of changes from then |
| the whole image, from the image of before | the process answers that a file can not carry the edit, or the process fails | a process that starts from the image of before applies the sources of now, and writes the image itself; the link; the base folder and the results of the new image |
| the whole image, from the sources | the apply refuses the edit; or the base folder has no image; or the process from the image of before fails | the loaded process, which writes the image itself, the link, the results of the image. The app folder of the first build stays. |

A process of these ways ends after the save. So it calls the image writer of
Julia itself (`image_write`), and the build holds the program one time. The
image writer runs a full collection, which writes a mark into each object: a
fork gets its own copy of nearly each page of its parent then. A process that
stays (a server, the measure `bench/fork_image.jl`) saves with a fork
(`image_save`), because the image writer changes the process that calls it.

**The driver and the provider work in groups (2026-12-04).** A driver that
infers the whole program first holds the typed code of each function until the
provider is done. So the driver of the loaded process gives the selected items
to the compile queue of Julia 16 at a time (`image_compile_groups!`), and the
provider takes the new pairs as a group when they are 1,000 functions or more
(`ApartTable`: `apart_table_start`, `apart_table_add!` for each group,
`apart_table_finish!`). The provider takes or makes the part of each function
of the group, and it answers the functions that a part serves now. Then the
typed code of each such function goes (`image_take_group!`): its source in
the list of the driver, and the typed code that Julia keeps in the code
instance of a function for an image build.

- Each group has a new interpreter: an interpreter holds the typed code of
  each function that it inferred. The marks of the queue carry over, so no
  group infers a function of a group before again.
- The items go to the queue in the order of the world from which their code
  holds, the oldest first. Most functions that a function calls then come
  before it, and one item brings few new functions.
- A new part calls another function by the name of its part, and that name
  comes from the code instance alone. The part of a function that calls a
  function with no name yet is made at the end (`apart_table_finish!`).
- A function with a constant answer keeps its source, which is one statement:
  the writer makes such a function itself.
- A later group finds no typed code of a function of an earlier group that
  can not be inlined, as for a function of another package file in stock
  Julia.

Measured on the test project `medium` (46,159 functions, 8 cores, a first
build with an empty store; `bench/build_memory.jl`):

| | one group (the build before) | groups |
|---|---|---|
| the data that the loaded process holds after the load (a full collection at each mark) | 117 MiB | 117 MiB |
| the same when the driver and the provider are done | 926 MiB, and 1,068 MiB after the emission of the parts | 514 MiB; at most 738 MiB after a group |
| the largest size of the loaded process | 4,764 MiB | 2,530 to 2,857 MiB |
| the peak of the job | 5,143 MiB, in the save | 3,740 MiB, in the link: the linker has 3,189 MiB |
| the first build | 162 s | 144 s |

The groups change the code of no function but two: with one source of this
package, a build with one group and a build with groups give object files with
the same bytes for 46,157 of the 46,159 functions, and the two manifests name
the same parts. The two others (specializations of
`Compiler.reprocess_instruction!`) have the same size and 55 other bytes; they
differ when only the order of the items changes also. The order of the
functions in the image follows the order of the work, so two such images do
not have the same bytes. Of the about 400 MiB that stay after the load, the
image data of the program is 86 MiB at most, the records of the parts for the
table are 27 MiB, and 5,711 code instances that are in no list of the driver
keep their typed code (250,000 statements).

**A heap limit from the live data: measured, and not in the build
(2026-12-04).** The collector of Julia has a limit for the heap that a process
can set (`jl_gc_set_max_memory`). A loaded process that sets it to a factor
times its live data, at the start of the prepare and after each group, and that
gives the free memory of the C allocator back (`malloc_trim`), was measured on
`medium` after the groups, in a first build with 8 cores:

| the limit | the largest size of the loaded process | collector time of the build | full collections of the loaded process |
|---|---|---|---|
| none (three runs) | 2,530, 2,786 and 2,857 MiB | 13 to 15 s | 11 to 12 |
| 4 times the live data | 2,616 MiB | 26 s | 46 |
| 3 times | 2,406 MiB | 45 s | 66 |
| 2 times | 2,161 MiB | 84 s | 124 |

In each run the linker is the largest process (3,189 to 3,203 MiB), and the
peak of the job is the link step (3,559 to 3,766 MiB). So the limit changes
neither of them, and it costs 13 to 71 s of a build of 144 s. The cause: the
largest size of the loaded process comes from the work on one group. The
typed code of a group lives until its group is done, so only a full collection
inside the group frees memory for the limit, and the collector gives few freed
pages back to the system. A full collection after each group does not lower
the size of the process (2,443 MiB before the save in the run with a
collection at each mark). The build has no heap limit. The next lever for the
loaded process is the size of a group, and for the job it is the linker.

**Measured on projectured (2026-12-05).** A first build of the executable of
projectured (its `main`, `c101fa8ed`) by the command, on Julia
`1.14.0-beta2.34` with `-O3 -g1` and 8 image threads, in a job with 8 cores. A
build of the merged branch (`bin/build_projectured`, Julia 1.13.4) of the same
sources ran in the same kind of job on the same day. Each build starts with no
compiled file of a package of the program in its depot. The memory of the job
is the anonymous memory of all its processes. The largest process is the
largest resident size of one process. A function of the image is a code
instance with machine code in a process that starts from the image:

| | the merged branch | the command, as it is | the command, with the content of the merged image |
|---|---|---|---|
| wall time | 1,548 s, 635 s of it a workload trace | 502 s | 585 s |
| processor time of the job | 2,313 s | 1,023 s | 1,156 s |
| memory of the job | 24.2 GiB | 7.6 GiB | 8.4 GiB |
| largest process | 23.9 GiB, the image process | 7.8 GiB, the loaded process in the save | 8.4 GiB, the loaded process in the save |
| the linker of the image | 1.5 GiB | 7.4 GiB | 8.2 GiB |
| functions in the image | 93,951 | 79,939 | 89,615 |
| of them, of the packages of projectured | 47,690 | 37,439 | 46,234 |

- The last column is a build with the lowering of before
  (`JULIA_USE_FLISP_LOWERING=true`), with the statements file of the workload
  trace of the merged build (22,785 statements), and with a workload file that
  gives each loaded package its name in the main module. The lists of calls
  that projectured compiles ahead name a closure by its number, and the
  default lowering of Julia 1.14 gives other numbers: 21.0 % of the calls do
  not resolve with it, against 13.8 % with the lowering of before.
- The steps of the last column: the app folder 2 s, 26 package files 30 s, the
  loaded process 512 s (the load 56 s, the statements 13 s, the prepare 400 s
  in 108 groups, the save 38 s), the link 13 s, the results of the image 28 s.
- The loaded process follows the size of the program. It holds 1.0 GiB after
  the load and 5.6 GiB when all groups are done, and the save adds about
  2.5 GiB. In the collect mode of the memory log, its live data is 0.21 GiB
  after the load and 2.52 GiB when the groups are done; the image data is
  0.7 GiB of it.
- The linker holds 7.4 to 8.2 GiB for 94,043 to 103,900 object files, and the
  process of the results of the image 2.4 to 3.0 GiB.

The measure went around two faults of the command. The two are corrected:

- A tracked package that the project of the application does not name as a
  dependency stopped the load ("no package ... in the environment"): a name
  alone finds only a direct dependency. The measure named the four such
  packages of projectured in the project. The project file of a tracked
  package names its identity now (`rc_tracked_id`), so the load
  (`rc_load_tracked`) and the modules of the program
  (`changes_program_modules`) need no name in the project. The digest of a
  check finds a package among the loaded ones (`chain_module`).
- `executable_cover` evaluated each statement of a statements file in the main
  module, where only the package of the application has a name, and it hid
  each failure: without the workload file of the last column, 705 of the
  22,785 statements compiled. It evaluates a statement now in a module that
  names each loaded package (`executable_statements_module`), as a build of
  PackageCompiler does. A statement that compiles no code stops no build: the
  process writes the count of the statements and the count of those into its
  log (a line `ES`), and the command reports the second count when it is not
  zero.

**Measured on the omnet IDE (2026-12-05).** A first build of the executable of
the omnet IDE (omnet-julia `5878ae4fc`, projectured `36c093ffc`) by the
command on Julia `1.14.0-beta2.35` (`054687f6c2`), and a build of the merged
branch (`bin/build_omnet_ide`) of the same sources, under the conditions of the
measure on projectured. The manifest of the application has 161 packages. The
project does not name 9 of the tracked ones:

| | the merged branch | the command, as it is | the command, with the content of the merged image |
|---|---|---|---|
| wall time | 2,005 s, 787 s of it a workload trace | 710 s | 921 s |
| processor time of the job | 3,010 s | 1,350 s | 1,698 s |
| memory of the job | 30.1 GiB | 8.8 GiB | 9.6 GiB |
| largest process | 29.8 GiB, the image process | 9.3 GiB, the loaded process in the save | 10.1 GiB, the linker |
| the loaded process, in the save | | 9.3 GiB | 9.5 GiB |
| the linker of the image | 2.5 GiB | 9.1 GiB | 10.1 GiB |
| functions in the image | 117,209 | 96,743 | 108,833 |
| of them, of the packages of projectured and of omnet | 58,650 | 46,218 | 57,122 |

- The last column is a build with the lowering of before and with the
  statements file of the workload trace of the merged build (28,344
  statements; 72 of them compile no code).
- The steps of the last column: the app folder 3 s, 59 package files 66 s, the
  loaded process 798 s (the load 80 s, the statements 18 s, the prepare 629 s
  in 139 groups, the save 64 s), the link 17 s, the results of the image 33 s.
  A job of another program with 10 cores ran beside this build. With no other
  job, in a run of the same day, the prepare of the same build took 526 s.
- The loaded process holds 1.1 to 1.4 GiB after the load and 6.1 to 6.2 GiB
  when all groups are done, and the save adds 3.1 to 3.2 GiB.
- The linker holds 9.1 to 10.1 GiB for 117,709 and 130,042 object files, and
  the process of the results of the image 2.8 to 3.3 GiB.
- The memory of the job is over 8 GiB in the save (8.8 and 9.0 GiB) and in the
  link (8.6 and 9.6 GiB).

**A name can stand for more than one code instance, and a module has one
declaration for it.** A first run of this measure, on Julia `4a2d85356f`, gave
an image that did not load: `undefined symbol: japart_14cb9613835dc6ec.2`. A
name of a part can stand for more than one code instance (`apart_table_add!`;
4,493 of the 110,391 function names of parts in this image do). The image
writer of Julia gave each call target of a module the name of its part
(`aot_link_output` in `src/aotcompile.cpp`). When the module held that name
already, because its code called a second code instance of the part, LLVM
added a number to the new name, and no object file defined that name. Here the
part is `Base._throw_boundserror_indices(::Vector{Type}, ::Int64)`, with three
code instances, and two functions of `Dates` in the code of the writer called
it. Change 28 of `documentation/design/julia-changes.md` (`054687f6c2`) sends the call to a
second code instance to the declaration that the module holds for the name.
With it the two executables of the table start, and the object of a part calls
no name with a number for this cause.

**The link of the image.** The command links the archive of the image with the
command and the linker of Julia for a system image (`executable_link_image`,
through `Base.Linking.link_image_cmd`): the lld that Julia ships, as the build
of Julia links its own image. Before, the link went through PackageCompiler,
which calls the compiler of the system and so GNU ld. Measured on one archive
of the image of the omnet IDE (129,868 object files, 2.0 GB; 2026-12-05):

| | GNU ld 2.46, through PackageCompiler | the linker of Julia (LLD 23.1.4) |
|---|---|---|
| time of the link | 17 s | 2.1 s with 8 threads, 2.9 s with 1 thread |
| memory of the linker, with no mapped file | 9.25 GiB | 0.99 GiB |
| resident size of the linker, with the mapped files | 10.13 GiB | 2.99 GiB |
| image file | 1,131 MiB | 1,094 MiB |

- The linker of Julia maps the archive and the output from their files, so
  most of its resident size is file cache, which the system can take back.
- The image file is smaller because the command of Julia compresses the debug
  sections.
- The executable starts with each image in the same time (the median of 10
  starts of `--build-info`, in turns on one core: 435 and 434 ms), and each
  image holds the same 108,833 functions.
- The command of Julia refuses an image that names a function that no object
  defines (`-z defs`): the link stops with "undefined symbol", and the build
  with it. GNU ld wrote such an image, and the fault showed only when a
  process loaded the image.
- The image has no name of its own (`SONAME`) and no run path. A process loads
  it by its path, and the libraries of Julia that it needs are loaded then.
- The build of the app folder still calls PackageCompiler, and that calls the
  compiler of the system for the executable.

Two first builds of the omnet IDE with this link, each from a depot with no
compiled file of a package of the program (2026-12-05, 8 cores; a test run of
another session with 10 cores ran beside them):

| | the build as it is | the content of the merged image |
|---|---|---|
| time of the command | 673 s | 798 s |
| time of the link step | 1.8 s | 1.8 s |
| memory of the linker, with no mapped file | 0.86 GiB | 0.99 GiB |
| memory of the job before the save, largest | 6.59 GiB | 6.97 GiB |
| memory of the job in the save, largest | 9.35 GiB | 9.50 GiB |
| memory of the job after the link, largest | 3.54 GiB | 2.97 GiB |
| image file | 1,021 MiB | 1,094 MiB |
| functions in the image | 96,744 | 108,834 |

The memory of the job is `memory.stat anon` of its control group, so it has no
file cache. Each executable starts as built, and no image has an undefined name
of a part. The save of the image now decides the largest memory of the job: the
loaded process holds its heap and writes the image data and the archive. For
the same content, three builds gave 9.03, 9.50 and 9.66 GiB in the save.

The folder `<app_dir>.build` holds the state: the store of the parts, the base
folder, the work folders, the prints of the inputs, and the record of the
builds (one line for each build, with its way and its reason). After a whole
image, the base folder holds the sources of that image, so the next small edit
gives a file of changes again.

**What the console shows (R36).** The first line names the way of the build,
the reason of a slower way, and the time of the last build of that way. Then
each stage has one line with its time, and the line of the stage that runs
changes each second: a count of its work where the stage has one, else a
clock, beside the time of the same stage in the last build. A child process
reports a stage with a line in its log file, and the build process reads the
new lines of that file on a timer (`src/progress.jl`). So a child writes its
log as it does with no progress, and a loop reports after a fixed count of its
work, not after a time. On an output that is no terminal, a stage prints a
line after 1 second, one each 30 seconds, and one at its end. The file
`build.log` of the state holds what the console does not show: the lists of
the bundle and the log file of each process.

**The whole image from the image of before (2026-11-26).** An edit that a file
of changes can not carry needs the whole image: a new global variable, a new
module, a statement with a state. A load of the sources infers each function
of the program again, and that is most of its time. The process of
`executable_next_image!` does not load the sources: it starts from the image
of before, in the output mode of an image build and with the flags of the
loaded process, but with object ids from addresses (the apply below).

```
  the image of before ──▶ the process writes the archive ──▶ link ──▶ the image
  the store, its list ──▶  1 the pairs from the image and the list
  the sources of now  ──▶  2 a copy of the sources, then the apply
                           3 compile again, the workload, the prepare
```

1. **The pairs.** The image holds nothing of the writer that made it, and no
   file beside it holds its state. `image_resume!` makes the pairs again: the
   manifest of the product in the store names the parts of the image and the
   system image that their names were made with, and each code instance of
   the image with machine code whose part the manifest names is a pair with no
   source. The manifest also names the image whose writer wrote it, by the
   identity that the image holds. When it names the image of the process, the
   prepare takes the version of the manifest for each code instance of the
   image with no check of its code (`apart_image_part`): the writer of the
   image served that code instance with that version, and Julia makes a code
   instance invalid when an edit changes what its code depends on. It is the
   rule of the session of a loaded process, for a process that starts from
   the image. A manifest of another image is a hint: the prepare then checks
   the record of each part against the code of the process, as each build
   does, so such a manifest costs time and gives no wrong code.
2. **The apply.** `changes_next_base!` copies the sources of now for the base
   folder of the next image, applies them as the process of the changes does,
   and then compares each source with its copy: a source that changed in that
   time ends the process. It keeps no ledger, no result and no record of the
   image of before, and it gives the image a new identity. The process is in
   the output mode, and each copy of it for the trial leaves that mode
   (`rc_leave_output_mode!`): the results of the image, which the trial
   compares with, come from a process outside the output mode, and code can
   ask for the mode. The workload statement of a package runs only in the
   output mode, so in a copy that stays in it the trial finds a difference
   that no edit made.
   A copy can leave the mode only in a process whose object ids come from
   addresses. With `--deterministic-object-ids=yes`, Julia gives an object
   that the process made a fixed id in the output mode and an id from its
   address outside it, and it decides at each call. The queue of an apply
   finds an item by its object id, so a copy outside the mode would not find
   the items that the process queued. So this process starts with
   `--deterministic-object-ids=no`. The loaded process keeps the fixed ids,
   which make two loads of the same sources fill each table of the image in
   the same order, and its copies stay in the output mode. The writer of
   Julia stores the id of each object in the image in each case, so a table
   by object id holds after a load.
3. **The image.** The code that the edit made invalid compiles again, the
   workload and the statements run again, and the prepare and the save are
   those of a loaded process. A function of the image takes its machine code
   from the part that the manifest of the image names, and each other function
   whose record holds from its part. A pair with no part that serves gets its
   source from inference again, and the writer compiles it; the next build
   makes its part.
   The selection of the driver asks for code by signature only for the methods
   that are new since the image (`image_selection`): the stock step asks for
   each method of the program, and one question reads each method of the
   function. The image holds the answers for its own methods, as
   specializations with their marks and their code.

The command puts the new base folder in the place of the old one only when
the image is linked, and the image of the old base folder goes first: a
command that stops in the middle leaves a base folder with no image, and the
next build loads the sources. When the process writes no image, for any
reason, the command loads the sources as before. So the command still refuses
no edit, and the line of its report says which process wrote the image.

A process that writes no image prints its reason in a line `EN` of its log:
the refusal of the apply, the error of the process, or that the image writer
wrote no archive. The report of the command names the reason of the process
from the image. When the loaded
process writes no image, no other way is left: the command ends with an error
that names the reason. The image and the executable of before stay, the base
folder has no image, and so the next build loads the sources again.
An error of the image writer in such a process is the error of the process.
`image_save`, the save of a process that stays, answers the exit code of its
fork (128 and the number of the signal for a fork that a signal ended). A fork
of the package ends when its parent ends (`rc_end_with_parent!`): the fork
that writes an image holds a copy of the memory of its process, and no process
reads its archive then.

What the image of such a process keeps: each method that an edit replaced or
deleted since the last load of the sources, as the image of a loaded process
that applied edits does. Dispatch does not find such a method. The process of
the next file of changes lists them at its start (`ChangesLook.gone`), so the
file deletes only a method that its own edit removed. A first build
(`first = true`) makes each product again from the sources.

Measured by the gate `test/gates/executable.jl` (the small test project, 6
cores of a machine with other work, wall time of the command in a process of
its own; 2026-11-25):

| build | way | time |
|---|---|---|
| the first build | the first build | 243.6 s: the normal build 170.2 s, the loaded process 68.8 s, the link 3.5 s |
| no edit; the sources of the first build again | nothing | 0.5 to 0.8 s |
| the body of a leaf function; a new function | a file of changes | 1.3 to 1.6 s |
| a new global variable; a new signature of a C entry (the apply refuses it); a base folder with no state (the process fails) | the whole image, from the sources (each one, before 2026-11-27) | 64.6 to 65.6 s: the loaded process 59.8 to 60.7 s, the link 3.8 s |
| a new global variable; another value of it; a new module with a function that leaves (2026-11-27, three in a row) | the whole image, from the image of before | 20.4 s, 17.0 s and 16.3 s: the process 14.6 s, 11.5 s and 11.0 s (the prepare 7.8 s, 4.9 s and 4.6 s; the save 5.7 to 5.8 s), the link 4.1 to 4.2 s. With the full check of each record (`bb65b97`): 22.6 s, 20.3 s and 19.2 s (the prepare 9.9 s, 8.4 s and 7.3 s) |
| the three edits above, and then a new function, a `using` of its name in another package and a call there, with another value of the global variable (2026-11-29, four such images, a file of changes between two of them) | the whole image, from the image of before | 21.0 s, 16.6 s, 16.2 s and 16.7 s |
| a new signature of a C entry (the apply refuses it); a base folder with no state (both processes fail) (2026-11-27) | the whole image, from the sources | 71.6 s and 68.2 s |
| an `export`; a `using` of a module on top of it (2026-11-26; before: the whole image) | a file of changes | 1.4 s and 1.7 s |
| a changed workload | the first build | 121.4 s: the normal build 58.1 s (each part holds), the loaded process 59.1 s |

- After each build the executable gives the output of a session from the
  sources of now, and the docstrings of the project are those of that session.
- The whole image from the sources takes about 65 s because a new process
  does the whole prepare again (45 to 47 s of the 60 s). A loaded process that
  stays does it only for new code (19.6 s from the edit to the executable,
  above); the command does not keep one.
- The whole image from the image of before takes 16 to 20 s (2026-11-27; the
  same gate, 6 cores of a machine with the jobs of another session). Its
  prepare is the read of the records of the 36,000 to 38,000 parts (4 to 5 s;
  the process takes each part of the image by the manifest of its image, with
  no check of its code), and for the first such image after a load of the
  sources also 2,100 new parts (3 s more): the driver of Julia selects a
  specialization with no machine code whose inferred source is absent, and an
  image keeps no inferred source of a function that no code inlines. The
  process has about 0.9 GiB resident before the save, and one such image in a
  job with 1 core takes 23.8 s (peak of the job 3.5 GB). After each image the
  digest of its program (each method with its place and its code, each
  global) is that of a load of its sources.
- The full check of the records refuses about 41 parts in each such image
  when no source changed. They are functions of groups that call each other
  (the lowering code and the compiler of Julia): a member with no part is
  inferred again, with another result than the inference of the whole group
  gave, and the identity of the code of its callers then differs from their
  records. With the manifest of the image those parts serve: each one is the
  code that the image holds for the same code instance. The link of the table
  drops a part that calls a name that the new image does not define.
- The test project of the gate has a constant that asks for the mode of the
  process through a function of the project. With a copy that stays in the
  output mode, the check of the stored results names the constant in the
  process from the image, and the gate fails.
- The fourth such image of the gate has an edit of two packages: a new
  function, a `using` of its name in another package, and a call there. Its
  apply queues the statements of the second package. When a copy of the
  process leaves the output mode with fixed object ids, the copy does not find
  the queued items, and the apply refuses the edit: "its evaluation in the
  program of before the edit defines other methods than the program holds for
  it". The command then loads the sources (76 s), and the gate fails, because
  the step needs the image of before. With object ids from addresses in the
  process from the image, the step takes 16.7 s.
- The image writers emit code with as many threads as the process can use
  (`executable_threads`), not with the count of the machine: with 32 threads
  in a job of 4 cores, the fork that writes the image took more than 8 GB.
- The command line (`julia -m CompilerServer build`) still runs the front of
  the first plan (`src/driver.jl`); the command is a function.

Measured on projectured (2026-11-25; four calls of the command, each in a
process of its own, with `-O3 -g1` and 6 image threads, in a job of 7 cores on
a machine with other work; wall time of the command; the memory is the largest
resident size of one process of the command):

| sources | way | time | memory |
|---|---|---|---|
| no first build | the first build | 2,768.6 s: the normal build 1,782.1 s, the loaded process 973.2 s (load 60.4 s, prepare 862.6 s, save 46.7 s), the link 12.2 s | 16.1 GB |
| a new body of a kernel function that has a docstring | a file of changes | 31.5 s: the process of the changes 31.4 s (the apply 28.2 s, of which the trial 25.9 s), the link of the file 0.02 s | 4.0 GB |
| a new global variable and a function that reads it | the whole image | 937.2 s: the process of the changes 29.4 s, the loaded process 887.4 s (load 59.9 s, prepare 775.6 s, save 49.0 s), the link 19.3 s | 16.1 GB |
| a new body of the kernel function again | a file of changes | 32.0 s | 4.0 GB |

- Each call took the expected way. A process with the image after the last
  call holds the three edits: the new function gives the value of the new
  global variable, the kernel function has its last body, and it has one
  docstring with the line of the sources.
- The whole image takes one third of the first build. Its cost is the prepare
  of the loaded process (776 of the 937 s), as on the small project.
- A small edit takes 32 s, and 26 s of them are the trial of the apply (2,468
  of 2,565 candidates compared). With the results of the image (the block "The
  trial takes the results of the image" above) the same edit takes 18 s.
- The memory of the job (each process, and the file cache that the kernel
  counts for it) reached 31.7 GB.
- The package files step made no file in these calls (0.3 s), because the
  normal build makes them (156 files with no native code; a process with
  `--pkgimages=no` takes such a file for each optimization level). With an
  empty depot the step alone makes 117 files in 44.9 s on 4 cores, and a
  second run makes none in 0.2 s.

Measured on projectured with the whole image from the image of before
(2026-11-27; the calls of the command on top of each other, each in a process
of its own, with `-O3 -g1` and 6 image threads, in a job of 7 cores on a
machine with little other work; wall time of the command):

| sources | way | time |
|---|---|---|
| no first build | the first build | 2,402 s: the normal build 1,489 s, the loaded process 879 s (load 60 s, prepare 759 s, save 57 s), the link 12 s, the results 21 s |
| a new body of a kernel function | a file of changes | 6.8 s |
| a new global variable and a function that reads it | the whole image, from the image of before | 221 s: the process of the changes 16 s, the process from the image 182 s (apply 71 s, prepare 69 s, save 40 s), the link 14 s, the results 8 s |
| a new body of the kernel function, with the two checks | a file of changes | 16.4 s |
| a new exported function, a `using` of its name, a call in another module | the whole image, from the image of before | 170 s: the process of the changes 10 s, the process from the image 138 s (apply 60 s, prepare 46 s, save 29 s), the link 14 s, the results 7 s |
| a new body of the kernel function, with the two checks | a file of changes | 16.5 s |
| another value of the global variable | the whole image, from the image of before | 171 s: the process of the changes 9 s, the process from the image 140 s (apply 59 s, prepare 49 s, save 30 s), the link 14 s, the results 7 s |
| no edit, the whole image asked for (`whole = true`) | the whole image, from the image of before | 96 s: the process from the image 74 s (apply 0.4 s, prepare 42 s, save 29 s), the link 14 s, the results 7 s |

- The whole image from the sources took 929 to 937 s for the same kind of
  edit (2026-11-25 and 26). So the process from the image takes 18 to 24 % of
  that time.
- Each call took the expected way, each executable runs, no check of an apply
  found a miss, and a process with each new image gives the new values (the
  global variable, the exported name in the three modules that show it, the
  call in the other module).
- The 96 s with no edit are the floor of this way today: the check of the
  records of the 127,000 parts (38 s of the prepare), the write of the image
  (29 s), the link (14 s), the results of the image (7 s).
- An edit adds 59 to 71 s for its apply in the process from the image. The
  trial runs again there with each candidate (30 to 37 s; 5 to 11 s in the
  process of the changes). On these sources it also runs twice: two workload
  statements of the project give another value in each process, and the rule
  of the reach does not hold for them.
- The process from the image has 2.7 to 3.1 GiB resident before the save. The
  largest process of such a build has 9.8 GB, and the job of one such build
  reached 11.5 GB with its file cache. The first build needs a job of 30 GB.
- The first such image after a first build makes about 29,000 new parts when
  the store does not hold them (44 s more in the prepare, measured in the run
  before); the images after it make 2 to 60. The image grows from 1,024 MB to
  1,039 MB.
- Before `bb65b97` the prepare of the process from the image took 537 to
  606 s on projectured, and such an image 659 to 751 s: the selection asked for
  the code of each method of the program by its signature (500 s in one
  thread). The loaded process of a first build still does so (500 of its
  879 s), as each stock build of a system image of projectured does.

### 11.4 Decision 2: the check of an apply with no new load

The trial needs a copy of the program of before the edit. The merged branch
gets it from a fork. A fork copies no memory: parent and child share each page
until one of them writes to it, and then that one gets its own copy
(copy-on-write). So a write of the child to normal memory never reaches the
parent.

The one exception is the JIT of Julia. On Linux it writes new machine code
through a file handle, not through a pointer:

1. At its start, the process opens the file `/proc/self/mem`. The handle then
   means "the memory of process 100", the process that opened it.
2. After a fork, the child (process 200) has the same handle. It still means
   "the memory of process 100".
3. The child compiles a function. The JIT writes the bytes through the handle,
   so they go into the parent. In the child, the place of the function stays
   empty.

Measured on the Julia branch (2026-11-23; 40 forks; parent and child each
compile 30 new functions at the same time; one Julia thread, one GC thread):

| | children that fail | the parent |
|---|---|---|
| a plain fork | most of them: "illegal instruction" or a segmentation fault | ends with a segmentation fault |
| the child first opens its own `/proc/self/mem` and puts it on the same handle number | 0 of 40 | all its 1,200 functions give the right value |

The repair is three system calls in the child (`open`, `dup3`, `close`), from
the code of the package. It needs no change of Julia. The merged branch does
the same in C (`jl_reactive_fork`).

The limits: Linux only; a process with one Julia thread and one GC thread; the
child must not use the event loop of Julia; and upstream gives no promise, so
a test of our own must guard it.

The owner, 2026-11-23: use the fork. It is in `src/replay.jl` (`rc_in_copy`,
`rc_fork_handle`, `rc_in_fork`). A process with one Julia thread on Linux forks
for each check; another process starts a new process, as before. Measured on a
busy machine: an apply of an edit of a body takes 3.0 to 4.0 s (before, on the
same machine: 11 to 19 s). The gate of the 55 edit cases passes with the fork:
43 applied, 12 refused, each as expected, and the program equals a fresh load.

What is left of the apply is the trial itself, 2.1 s: it evaluates each
expression whose result can depend on an edit, and it does not know yet which
of them the edit can reach.

The ways, for the record:

| way | cost |
|---|---|
| A fork with the repair of the handle (my recommendation) | milliseconds; the limits above |
| A new process that loads the project (today) | 4 s for each check here; minutes for a large project |
| A second loaded process that waits for the next trial | the memory of the project a second time, and a new load in the background after each trial |
| Apply at once, and do the trial after the products, in the background | A product has no check for some seconds. A trial that fails needs a whole build. |

### 11.5 Decision 3: names that come from the history of the process

The owner, 2026-11-23: fix it. The way is not chosen yet.

Julia gives a closure (an anonymous function, a `do` block, a generator) a
name that depends on what the process evaluated before. It has two rules:

1. **At the top level:** a counter of the module, as in `var"#159#160"`.
2. **Inside a function `f`:** the first name of the form `f##0`, `f##1`, ...
   that the module does not have yet.

Measured: the same definition, evaluated three times in one process.

```julia
f(v) = map(x -> x + 1, v)
```

| evaluation | name of the closure |
|---|---|
| 1 | `var"#f##0#f##1"` |
| 2 | `var"#f##2#f##3"` |
| 3 | `var"#f##4#f##5"` |

A writer process loads the source once, so it gives the name of evaluation 1.
A loaded process that applies an edit of `f` gives the name of evaluation 2.
So the code of the closure, and the code of Base for it (`map`, `iterate`),
have other names in the two processes, and their parts can not go from one to
the other. This holds for each edit of a function that has a closure, which is
most real code. In the test project it shows as 576 parts for each edit, and
about 110 more parts of functions that call such code. With them, the parts of
an edit cost about 6.3 s of CPU time; without the 576, about 2.5 s; the
changed code alone is about 60 parts.

The names matter only when two processes evaluate the same source and must
agree. The ways:

| way | what it needs |
|---|---|
| The loaded process gives an expression that it evaluates again the names of its first evaluation. | A way to set the counter of a module, and a way to make the old names free again: two small changes of Julia. |
| Julia makes the name from the place of the definition, not from the history. | A change of the lowering of Julia, which upstream is replacing now. |
| The loaded process writes the products itself, in a fork, as the merged branch does. | No name must agree in the cycle of the person. The names still differ from a whole build, and from the batch writers of agents. |

### 11.6 Decision 4: an edit that makes a statement give another result

The design of this decision is open (it started 2026-11-30). This section
holds the facts, the options, the probe, the design of a check with the
rule that the owner chose on 2026-12-01 ("The design of the check", below),
and the design for a name that leaves, in the way that the owner chose on
the same day ("A name that leaves: the design as built"). The check is built
("The check as it is built", below), and the design for a name that leaves
is built.

**The problem.** A top-level statement of a program can change each object of
the program. When an edit changes what such a statement does, the apply
evaluates the statement again. The file of changes holds only what the
package looks for (methods, names, exports, used modules, docstrings, new
code), and no look finds what else the statement wrote. So the build writes
the whole image.

**The example in projectured.** Each sub-module of the kernel has an `export`
line, and a loop in `source/kernel/KernelModule.jl` exports the names of each
sub-module again:

```julia
# source/kernel/clock/ClockModule.jl
export Clock, get_clock_time, set_clock_time!

# source/kernel/KernelModule.jl: a loop that runs when the kernel loads
for _n in names(parentmodule(@__MODULE__); all = true)
    ...
    Core.eval(@__MODULE__, Expr(:export, _n, (s for s in names(_m) if s !== _n)...))
end
```

A new name in the `export` line of `ClockModule` makes the loop give another
result. With no check of what the loop wrote, the build writes the whole
image: 150 to 170 s. With the check of the written pages it writes a file of
changes: 25.1 s for one such edit (2026-12-05, "The times" below). A name
that leaves the `export` line was refused, because the loop takes no export
back, and the build loaded the sources: about 15 minutes, in a job of 30 GB.
With the replay of the shown names it gives a file of changes: 33.4 s for one
such edit (2026-12-06, "The times of a name that leaves" below).

**How often** (the last 400 commits of projectured that change a source file,
2026-11-08 to 2026-11-30, counted by the export lines, the module headers and
the top-level assignments of each file before and after the commit):

| kind of edit | commits | the way today |
|---|---|---|
| an exported name comes | 121 (30 %) | a file of changes when the check of the written pages accepts each word, else the whole image |
| an exported name leaves (also a new name of an exported function) | 23 (6 %) | a file of changes when the replay of the shown names runs and the check of the written pages accepts each word; the whole image when the check does not; else a load of the sources |
| a new module | 4 (1 %) | the whole image |
| a new global variable with no `const` | 0 | the whole image |

The owner, 2026-11-30: the design takes the first two rows first.

**The whole image has a floor.** On projectured the write of the image takes
29 s and its link 14 s, when each other step takes no time: the stock writer
writes the heap and the code of 127,000 functions into one archive of about
1 GB, and the linker links all of it. So seconds need a small file beside the
image, and the question is what the small file can hold.

**Two small files side by side.** The overlay of the merged branch and the
file of changes are the same idea: the image of the first build stays, a small
file comes beside it, and the program applies the small file at its start.
They differ in how the build finds what changed.

![The overlay and the file of changes](diagrams/delta-files.svg)

| | the overlay of the merged branch | the file of changes |
|---|---|---|
| how the build finds what changed | from the memory of the process: Julia marks each page of the image that the process writes, and the writer compares each object of such a page with the image | from looks at the program before and after the apply, one look for each known kind of change |
| what the file holds | each word of the image that differs, the new objects, the new code | the new objects, the new code, and a list of changes of known kinds |
| who applies it at the start | the loader of the branch writes the words into the image in memory | the stock loader loads the file, and the package does each change of the list again |
| what a statement wrote | it is in the file, whatever it is | it is not in the file |
| the start of the program | 110 ms against 60 ms with the image alone (projectured) | 0 to 15 ms more (the small test project) |
| what Julia needs | about 2,700 lines of C in the image writer and the loader (the commits of the branch that name the overlay), and the image format of the branch for the code | one change of 24 lines (`jl_set_session_methods`) |

The merged branch has two more forms of the write (a setting of its build).
"Whole" writes the heap of the program again and links the code of before
with the new code: 7.0 to 7.6 s for a rebuild of its sample with 65,000
functions. "By pages" copies the pages that did not change from the file of
the image and writes only the objects of the other pages: 3.1 to 3.3 s there.
The overlay takes 2.1 to 2.6 s there, and 9.0 s for a rebuild of projectured.
Each form needs the image writer of the branch.

**The options.**

- **A. The overlay of the merged branch, brought to the Julia branch of this
  package.** It holds each change. It is the largest change of Julia of this
  work: the Julia branch has about 2,000 lines today. Its code half is not
  needed here: the file of changes holds new code as a stock package file.
- **B. The file of changes also holds what a statement wrote.** The data half
  of the overlay, made by the package: the trial evaluates a statement in a
  copy of the process, and the operating system knows each page that a copy
  wrote. The package compares the objects of those pages with the process of
  before, and the file lists each word that differs as data. The install
  writes the words at the start of the program. A change of an object of a
  kind that the package can not carry gives the whole image, as today. Not
  probed. Two changes of the Julia branch help: the object of an image by its
  place (change 21) and the list of the objects of an image (change 23).
- **C. A faster whole image in the stock format.** It holds each change, and
  it does not reach seconds: the write and the link are 43 s today.
- **D. A declared form for the statement.** The project replaces the loop
  with a form that this package knows, for example a macro that exports the
  exported names of each sub-module again. The package then knows what the
  statement writes, and the file of changes carries it as exports. It covers
  only a statement with a declared form: each other statement keeps the whole
  image. projectured has such a loop in 47 files.

One more way does not hold: the program evaluates the statement again at its
start. A statement is not safe to evaluate two times (a `push!` into a list
adds its item again), and the start of the program must stay below 100 ms
with no compile.

**A and B differ in two points.** Who finds the pages that the process wrote:
a fault handler in the loader of Julia (A), or the operating system (B, on
Linux only at first). Who compares the objects: the image writer of Julia,
which knows each object of the runtime (A), or the package, which knows a
list of kinds and gives the whole image for each other kind (B). So A holds
each change, and B holds each change of a kind of its list. A fault of the
list of B gives a slow build when a kind is not in the list, and a wrong
program when a kind is in the list and the package carries it wrong.

**B in a smaller form.** The owner, 2026-11-30: "how about storing the names
with reflection after each compile ourselves and compare that?" The file of
changes does this compare now. The look at the start of the process holds the
names that each module shows, and the selection lists each name that a module
shows in another way after the apply (`changes_new_shown`). So the compare
finds the exports of the loop, and the install does them again at the start
of the program. The compare does not give the proof that the loop wrote
nothing else: a `push!` into a list of the image changes no name. In the
smaller form the compare stays the carrier, and the pages that the process
wrote are only the proof. When the looks explain each object that differs,
the file carries the edit; else the build writes the whole image. The file
gets no new kind of content, and the start of the program does not change.

**The probe of the smaller form** (2026-11-30; the owner: "Yes, probe it").
A script runs one statement in a process that starts from an image, as the
process of the changes of a build starts. It clears the soft-dirty bits of
Linux (`/proc/self/clear_refs`), runs the statement, and reads the bits
(`/proc/self/pagemap`). It also compares each page of the image with a copy
that it made before the statement. Then it finds the owner of each word that
differs: the object of the image that points to the word, and so on up to an
object with a name. The script changes nothing in the package. Each case runs
in a process of its own: ten on the image of the small test project (a mapping
of 188 MB), and three on the image of projectured (821 MB) with the loop of
`KernelModule.jl` from its source file.

| the statement | pages with the bit | pages that differ | pages that differ with no bit | words that differ | the owners of the words |
|---|---|---|---|---|---|
| `nothing` | 0 | 0 | 0 | 0 | |
| a run of the garbage collector | 6 to 10 | 2 to 5 | 0 | 2 to 5 | the dispatch cache; the name table of the module, for the name `GC` |
| the loop again, no new name | 72 to 73 | 52 | 0 | 69 to 70 | the caches of methods and of types, the method table, the tables of the module |
| the loop again after a new `export` | 73 to 74 | 53 | 0 | 73 to 74 | the same, and the binding of the name (its flags, its partition) |
| the same, and a `push!` into a list | 74 to 75 | 54 | 0 | 74 to 75 | the same, and the vector of the global `PAINTERS` |
| a store into an item of that list | 1 | 1 | 0 | 1 | the data of the vector of the global `PAINTERS` |
| the first call of a function with a new type | 24 to 25 | 18 to 20 | 0 | 38 to 40 | the caches of methods and of types |
| a new function | 7 | 5 | 0 | 8 | the method table, the tables of the module |
| a new function with a docstring | 12 | 8 | 0 | 20 | the same, and the store of the docstrings of the module |
| another value of a global variable of the session | 0 | 0 | 0 | 0 | |
| projectured: the loop of `KernelModule.jl` again | 147 | 64 | 0 | 85 | the caches of methods and of types, the method table, the tables of `KernelModule` |
| projectured: the same after a new `export` in `AgentModule` | 142 | 57 | 0 | 75 | the same |
| projectured: the same, and a `push!` into a list of the image | 143 | 58 | 0 | 81 | the same, and the vector of the global `DocumentModule._VECTOR_PROTOCOL` (4 words) |

The answers to the four questions:

1. **The operating system names each page that the process wrote.** In each
   of the 13 cases, no page whose bytes differ is without the bit. The bit is
   on more pages than those that differ, because a write of the same value
   also sets it.
2. **The loop of projectured writes about 80 words on about 60 of the
   210,268 pages**, also when no name is new. Each evaluation of the loop
   makes a closure type and its methods again (the generator in its `export`
   line). So the method table, the tables of the module and the caches of the
   compiler change each time. The check can not ask "did the statement write
   nothing". It must put each word that differs into a class.
3. **The owner of a word tells the class; its type does not.** A
   `Vector{Any}` is a list of the compiler (the roots of a method, the back
   edges of a method instance) and it is the list of a global of the program.
   With the owner, each word of the 13 cases is in one of three classes:
   - a cache or an edge list of the compiler: the specializations and the
     roots of a method, the back edges and the code of a method instance, the
     cache of a type name, the dispatch cache of the method table, the back
     edges of a binding;
   - a table that the looks of the file of changes read: the definitions of
     the method table, the tables of a module, the flags and the partitions
     of a binding, the store of the docstrings of a module;
   - the data of a global of the program. Only the cases with a `push!` or a
     store into a list have such a word.
   An object that the session made is not in the image, so the check does not
   see a write into it. The file of changes carries such an object as a new
   value.
4. **The check takes milliseconds.** On the image of projectured, in one
   process on one core with a machine load of 3.5: the clear of the bits
   4.4 to 4.7 ms, the read of the bits 6 to 8 ms, the loop 13 to 23 ms. A
   compare of each page with a copy takes 44 ms, so a system with no such
   bits can do the check too. One pass over 1 GiB that finds the words that
   point to one of 500 addresses takes 146 ms with a bit table (2.2 s with a
   plain search); the search of the owners needs one such pass for each
   level. The script itself lists each pointer of the image for its report
   (2.6 to 3.1 s), which a build does not need.

What the probe did not do:

- It ran the statement alone. It did not run the check in the process of
  the changes of a build, where a copy of the process evaluates the
  statement. That run needs a first build of the small test project with the
  loop in its sources, in a job of 13 GB, and the machine had 11 GB.
- The script finds an owner by a search for the words that point to an
  object. A build needs a rule that is sound: each object that points to a
  changed object must be of a known class, and a word with no known owner
  gives the whole image.
- It ran on Linux only.

**The rule** (the owner, 2026-12-01: "Yes, design it with that rule"). A word
of the image that differs after the apply is accepted when its owner is a
cache of the compiler or a table that a look of the file of changes reads.
Each other owner gives the whole image.

**The design of the check.** The assistant proposed it. It is built, and "The
check as it is built" (below) has each point where the code is not as this
design. In the diagram, a red border marks a part that the check adds.

![The check of the written pages](diagrams/written-pages-check.svg)

1. **Where the check runs.** In the process of the changes, around the
   evaluations of the apply (step 6 of the apply, `child.jl`). So it checks
   the evaluation that stays in the process and that the file is written
   from. The trial is no place for it: a copy of the trial evaluates in the
   interpreter, and it evaluates other candidates too.
2. **When it runs.** Only when the queue of the apply holds an evaluation
   again that the file does not carry by its kind today: a statement that the
   edit changed (id X), a statement whose result changed (D2), an expression
   that read a file with another content (E1). Each other edit runs as today.
   So an edit that gives a file of changes today does not become slower, and
   it can not go to the whole image because of the check.
3. **The content of before.** Just before the first evaluation, the process
   makes a copy of itself with `fork`, as the trial does (`rc_in_fork`). The
   copy holds each page as it was. The system copies only a page that the
   process writes after the fork. The copy does one thing: it answers the
   content of the pages that the process names. Then it ends.
4. **The pages.** The process clears the soft-dirty bits of Linux before the
   evaluations, and it reads them after. The bits name each page of the image
   that the process wrote.
5. **The words.** For each such page, the process compares each word with the
   word of the copy. A word with the value of before did not change. So a
   store of the same value does not count, and a value that the apply set and
   set back does not count.
6. **The owner of a word: the owner map.** A walk over the tables of the
   runtime, through their typed fields, gives the address range of each
   object that the rule accepts: the method table, each method, method
   instance and code instance, each type and type name, each module of the
   program with its names and their partitions, and the docstrings. A list
   that a field of such an object holds (the roots of a method, the back
   edges of a method instance) gets a range of its own, with the object and
   the field as its label. The walk reads only real fields of real objects,
   so a range never names a wrong owner. The search for pointers of the probe
   is not such a way: raw data can look like a pointer, and an object that no
   word points to gets the owner of its neighbour. The search stays for one
   use, the text of a reason.
7. **Who makes the map, and when.** The results process makes it, one time
   for each image: it starts from the image, and one image pays for its work
   one time today (`changes_results`). The map holds each range by its place
   in the image, so each process from the image can use it. An object of the
   image does not move, and no other object gets its place. A range that the
   map does not hold gives the whole image, so a map that lacks a range makes
   a build slow and never wrong.
8. **The classes.**

   | the owner of the word | accepted | why |
   |---|---|---|
   | a cache or an edge list of the compiler: the specializations and the roots of a method, the back edges and the code of a method instance, a code instance, the cache of a type name, a type, the dispatch cache, the back edges of a name of each module | yes | the program makes it again by itself, and the file of changes holds the new code |
   | a table that a look reads: the definitions of the method table, the tables of a module of the program, a binding of such a module and its partitions, the docstrings of such a module | yes | the look finds the change, and the file carries it (methods, names, exports, used modules, docstrings) |
   | the header of an object, when only the bits of the garbage collector differ | yes | the collector marks an object that got a pointer to a new object; the pointer is a word of its own |
   | the counter of the generated names of a module of the program (proposed) | yes, and the file carries its value | each closure takes a number from its module (`#12#13`), so the loop moves the counter at each evaluation; the install moves the counter of the program forward to the value |
   | the state of this package (proposed, not probed): the values of the globals of its modules | yes | the apply writes its own ledgers; the program does not read them |
   | the value of a global variable of the program, and each object below it | no | this is what a statement wrote, and no look reads it |
   | a table of a module that is not of the program | no | no look reads it |
   | a word in no range of the map | no | its owner is not known |

9. **The answer.** When each word is accepted, the build goes on as for a
   change that the file carries: compile again, the looks, the write of the
   file. Else the build writes the whole image, as today, and the reason
   names the word and its owner.
10. **Where the check can not run.** A process that can not fork (a system
    that is not Linux, a process with more than one Julia thread) and a
    kernel with no soft-dirty bits give the whole image, as today. A later
    way for such a system: a checksum of the words of each page that are in
    no accepted range, before and after the evaluations.
11. **What the file carries.** The looks carry the change, and the check is
    only the proof that they carry all of it. One item is new: the value of
    the counter of the generated names of each module whose counter moved.
    The file of today does not hold it, also for a new method with a
    closure, so a program that evaluates new code in such a module while it
    runs can get a name that the file holds.

**The tests of the design** (2026-12-01; scripts with no change of the
package, `pg_owner.jl` and `pg_fork.jl` in `documentation/study/probe`; each case in a
process of its own, on one core, with a machine load of 5).

*The owner map.* The walk runs before the statement, and each word that
differs after it is looked up in the ranges of the walk.

| | the small test project | projectured |
|---|---|---|
| the image | 187.6 MB | 821.4 MB |
| ranges of the walk | 1.37 million | 5.48 million, of 4.89 million objects and lists |
| the part of the image in a range | 82.8 MB | 386.2 MB |
| the walk, compiled | 0.30 to 0.34 s | 1.41 to 1.42 s |
| the walk the first time, with its compile | 1.7 to 1.9 s | 4.8 to 4.9 s |
| the sort of the ranges | 0.05 s | 0.26 to 0.49 s |

In each of the 13 cases of the probe, each word that differs is in a range.
The words of the three cases of projectured:

| the statement | cache of the compiler | table that a look reads | bits of the collector | the counter | data of a global |
|---|---|---|---|---|---|
| the loop of `KernelModule.jl` again | 63 | 5 | 11 | 1 | 0 |
| the same after a new `export` in `AgentModule` | 63 | 6 | 11 | 1 | 0 |
| the same, and a `push!` into a list of the image | 63 | 8 | 12 | 1 | 3 |

The rule refuses only the cases that write the data of a global: the `push!`
(1 word on the small test project, 3 on projectured: the vector of
`DocumentModule._VECTOR_PROTOCOL`) and the store into an item of a list
(1 word). The first run of the walk left 10 to 12 words with no range and
1 word at a name of `Base`, and they showed two things that the walk reaches
now. A list of the runtime with
a hash index holds the index as its first item (the leaf cache, each table of
the type map, the interference set of a method). And a back edge list is a
list of the compiler at a name of each module: the loop adds a back edge to
`Base.getfield`.

So the map is made one time for each image and not in each build: the walk
of projectured takes 1.4 s. The file of the map has four bits for each word of
the image ("The check as it is built").

*The copy of before.* The script forks, clears the bits, runs the loop, reads
the bits, asks the copy for the content of before of each page with the bit,
and compares each word.

| step | the small test project (0.3 GB resident) | projectured (0.9 GB resident) |
|---|---|---|
| the fork | 4.5 to 10.8 ms | 32.4 to 33.1 ms |
| the clear of the bits | 0.8 to 1.0 ms | 3.6 ms |
| the loop with the copy (alone) | 8.8 to 12.7 ms (7.5 to 11.6 ms) | 24.8 to 26.0 ms (21.3 to 25.5 ms) |
| the read of the bits | 2.0 to 2.7 ms | 15.5 to 15.6 ms |
| the pages from the copy, and the compare | 4.2 to 5.1 ms, 72 to 76 pages | 4.7 to 5.5 ms, 139 to 148 pages |
| the end of the copy | 0.7 to 1.9 ms | 31.8 to 32.5 ms |
| all | 22 to 33 ms | 113 to 115 ms |

The words that differ are those of the probe with a full copy of the image:
65 to 70 on the small test project, 71 to 83 on projectured. So the check
adds about 0.1 s to a build of projectured, and most of it is the fork and
the end of the copy.

**The check as it is built** (2026-12-05; `src/pages.jl`, with its callers
`rc_apply_tracked`, `changes_build`, `changes_results` and `changes_select`).
The points below are where the code is more than the design, or not as the
design.

- **The file of the map.** `owners.map` in the base folder of an image: one
  text line (`owners <identity> <words> 2`), then four bits for each word of
  the heap of the image. The design had two bits, and the check has seven
  classes. The results process writes the file before its other work, as a
  draft that it then moves into place. A check starts only with a whole map
  that has the identity of the image of its process.
- **The classes.**

  | class | what can differ in the word | the words |
  |---|---|---|
  | no owner | nothing | each word that the walk gives no class |
  | accepted | each bit | a cache or an edge list of the compiler, the table of the global roots of the runtime, and a table that a look reads |
  | header | the four bits of the collector | the header of each object that the walk reached |
  | counter | the low 32 bits | the counter of the generated names of a module of the program; the most arguments of a method for a type name, which the load of a method sets |
  | scan marks | one byte | the byte of a method with the marks of the scan of its source |
  | mark byte | the second byte | the mark of a module of the program for an export after its load; the count of the entries of a type name in the type map |
  | state of this package | each bit | the values of the globals of this package, and the registry of the log ids of Julia, whose content the apply gives back after the evaluations |

- **Words that get no class, because no look reads them.** A statement can
  change each of them, and a file of changes does not carry it:
  - the flags of a used module, and the mark of a module for a used module
    that gives its names on (`Base.Experimental.@reexport`);
  - the limit of the methods that the inference looks at, of a module and of
    a type name, the two other limits of the inference of a type name, and
    the compile options of a module;
  - the value of each global, and each object below it;
  - each table of a module that is not of the program;
  - the line table of a method, and each other field of a method that is
    not a cache, an edge list or a field that a look reads.

  The walk gives a class to a list only where the runtime owns the list
  alone. A list at a field that can also hold a value of the program (the
  constant result of a function, in a code instance) gets none.
- **The type map.** A table of a level holds the hash index of its keys as
  its first item, and then a key and a value for each entry. A value can be
  one more table: the runtime splits a table of type names by the type again
  (`jl_typemap_memory_visitor` in `src/typemap.c`). The walk enters each
  table. The first walk did not enter a table in a table. The measure on
  projectured found it: the check did not accept 4 words of such a table,
  and the build wrote the whole image.
- **The table of the global roots.** The runtime keeps one object for each
  value that code holds as a constant (`jl_as_global_root` in
  `src/staticdata.c`). The definition of a method adds each string of its
  body, and the compile of a top-level statement with a loop adds each
  literal value and each quote of the statement. The table is a list and
  the hash index of the list, two memory objects of the image. Julia exports
  the two variables that hold them (change 29 of
  [julia-changes.md](julia-changes.md)), and the walk gives the two memory
  objects and their data the class "accepted" (`pages_global_roots!`).

  The runtime owns the table alone, and a program reads no word of it. A
  value of the table that the program uses has a holder of its own: the roots
  of its method, its type, or the code of a file of changes. The load of a
  file adds each value of its code to the table of the process that loads
  it. The writer of an image leaves out a value that only the table holds.
  So a write into the table changes no result of the program, and a file of
  changes does not carry it.

  ```julia
  export leaf2                                   # an export line of the low package gets a name: the loops of the application run again
  leaf25(x) = x * 4 + sizeof("a text") - 6 + 1   # the application defines it after its loops: the definition adds "a text"
  # the check:   1 word of the list and 1 word of the index differ, and they are accepted: a file of changes
  # on a Julia that does not export the two variables:   "an evaluation wrote the word +851a7f8 of the image,
  #     whose owner a search from the globals did not find, and 1 more words", and the whole image
  ```

  The check starts before the first statement that runs again, so it sees
  the definition of a method only after such a statement. The walk reads the
  table at its start, when the two memory objects are those of the image.
  The runtime packs a full list in place, or it copies the list to a new
  memory object, which is outside the image (`jl_idset_put_key` in
  `src/idset.c`). The process then writes no word of the image for that part
  of the table. A part that left the image before the walk gets no class: a
  process that still writes that part in the image gives the whole image.
- **Two looks more.** They run in each build, with or with no check
  (`changes_select`), and each gives the whole image with its reason.
  - *A method of a module that is not of the program:* a new method of a
    module of an image, or a method of an image that is not current since
    the look. The method table is one table for the methods of all modules,
    so the check accepts its words, and a file carries only the methods of
    the modules of the program.

    ```julia
    @eval Base.Unicode normalize(x::Symbol) = x     # a statement that the edit changed
    # the check alone:  it accepts each word of the method table, and the file holds no such method
    # with the look:    "a method of a module that is not of the program: Base.Unicode.normalize"
    ```
  - *A used module that gives its names on:* the flags of the used modules
    of a module of the program are not those of the look. A module with more
    than 7 used modules holds its list outside the image, so the check does
    not see its flags. The install of a file gives a used module with no
    flag.

    ```julia
    Base.Experimental.@reexport using ..GenLow      # a statement that the edit changed
    # the check alone:  it sees the flags only of a list that is in the module
    # with the look:    "a used module that gives its names on: GenApp uses GenLow"
    ```
- **When the check starts.** Before the first change of the queue with the
  id X, D2 or E1, and only when each change of the queue has an id that a
  file carries or one of these three ids. The queue grows while the apply
  evaluates, so the check starts late, and it covers each change after its
  start. An apply has one check. The check starts and ends inside the
  wrappers of the evaluations (the empty storage of the task, and the new
  registry of the log ids).
- **Before the copy.** The process waits for each task
  (`jl_task_wait_empty`), flushes its output, and runs a full collection.
  Then it makes the copy. There are two reasons.
  - Julia starts a task in each process that waits for its first run (the
    listener for a profile). Its first run stores into the table of the open
    handles of Julia (`Base.uvhandles`), which is an object of the image. A
    process that never waits runs this task for the first time at the end of
    the check.
  - An object of the image that got a pointer to a new object waits in the
    remembered set of the collector, with other bits in its header. A later
    collection takes it out and changes the bits again. After a full
    collection no object waits. A write to a pipe after the collection
    stores into the table of the open handles too, so the collection is the
    last work before the copy.
- **After the evaluations.** The process waits for each task again, runs a
  full collection and a quick collection, and waits again. Julia does the
  same before it writes the file (`jl_write_compiler_output`). So the check
  sees what a task, a timer or a finalizer of a statement writes after the
  statement ends. When the wait is longer than 10 ms, the runtime prints
  "Waiting for background task / IO / timer to finish".

  ```julia
  const PENDING = Int[]                          # an object of the image
  @async (sleep(1); push!(PENDING, 42))          # a statement that the edit changed
  # a whole build:   PENDING holds 42 (Julia waits for the task before it writes the image)
  # the check:       the push is in the check, and the build writes the whole image
  ```
- **The counter of the generated names.** The look keeps the counter of each
  module of the program, the file carries the counter of each module whose
  counter moved, and the install moves the counter forward. A closure at the
  top level takes a number from the counter. A closure in a function does
  not: its name comes from the function.
- **The answer.** `changes_build` goes on to the file when each id of the
  apply is carried or checked, and the check accepted each word. Else the
  build writes the whole image, and the reason names the first word and its
  owner:

  ```
  a change that a file of changes does not carry: D2 GenApp.jl:20 other;
  an evaluation wrote the word +492ce0 of the image, the vector at the
  global GenApp.KEPT_NAMES, and 1 more words
  ```

  The text of the owner comes from a search by breadth from the globals, of
  at most 4 million objects. A word of a table of the runtime has no such
  text.
- **Where the check does not start.** The build then writes the whole image,
  with one of these reasons: the base folder has no owner map; the map is
  not that of the image of the process, or it is not whole; this Julia does
  not read an image by object; the process can not make a copy of itself or
  a pipe; the system does not name the pages that a process writes, or does
  not clear the bits.
- **The tests.** The unit tests "the owner map of an image" and "the check
  of the written pages" run each class and each case of this list in the
  test process, with `Base.Order` as the program. The gate `changes` has
  three cases on the small test project, whose application module has loops
  of the form of projectured: "an export of a function of the first build"
  must give a file of changes with the bytes of a whole build, and "an
  export of a function of the middle package of the first build" must give
  the whole image with the reason at the global `KEPT_NAMES`, because its
  loop also stores each name in a list. The third case has two edits: the
  same export of the first case, and "the body of a leaf function of the
  application with a new text". The build evaluates the loops again and then
  defines the method, whose string goes into the table of the global roots:
  the answer must be a file of changes.
- **The times** (2026-12-05, our Julia `1.14.0-beta2.35`, one Julia thread in
  the process of the changes).

  | | the small test project | projectured |
  |---|---|---|
  | the owner map: words with a class | 9,575,307 | 39,282,595 |
  | the owner map: time of its write in the results process | 0.54 s | 1.04 s |
  | the owner map: bytes of the file, against the image file | 12,301,044 against 245,653,040 | 44,144,208 against 872,509,560 |
  | the edit | an export of a function of the first build | one more name in an `export` line of `ProjecturedKernel.AgentModule` |
  | pages written, words that differ, words not accepted | 170, 268, 0 | 330, 367, 0 |
  | from the start of the check to its end, with the evaluations | 64.0 ms | 395.1 ms |
  | of it: the wait and the collection before the copy | 12.4 ms | 117.4 ms |
  | of it: the wait and the collections after the evaluations | 8.0 ms | 123.3 ms |
  | the process of the changes for the edit, which writes the file | 0.73 s | 24.5 s |
  | the build of the edit, wall time | not recorded | 25.1 s |
  | a build of the same edit that writes the whole image | not recorded | 149.0 s |

  For projectured the job has 8 cores and a limit of 16 GiB. The first build
  takes 474.2 s, and the largest memory of its job is 12.0 GiB. The build of
  the edit needs 3.4 GiB. Two jobs of another work ran on the machine beside
  the build of the edit.

  Of the 24.5 s of the process of the changes, the apply takes 23.1 s. The
  trial of the apply takes 20.5 s: it compares 2,564 of 2,701 candidates,
  because the edit touches 21,995 names. So the trial decides the time of
  this edit, and the check does not.

  The executable of the build of the edit starts 5 of 5 times, and the image
  has the new export in each module that gives the name on. The 149.0 s are
  of a build whose walk of the owner map did not enter each table of the
  type map, so its check did not accept 4 words.

**What the check does not see, and what is not tested.**

- **A write into memory outside the image.** The check reads the pages of the
  image. An `__init__` function can give a list of the image a new store at
  the start of each process:

  ```julia
  const BUFFERS = Vector{Int}[]            # an object of the image
  __init__() = resize!(BUFFERS, 8)         # its items are outside the image from here
  BUFFERS[1] = [1, 2, 3]                   # a statement: this write is not in the image
  ```

  A whole build keeps the write of the statement, and a file of changes does
  not. The carried kinds of today have the same limit. A way to close it, not
  designed: the process looks for each word of the program data of the image
  that points out of the image before the evaluations, and the copy of before
  gives the objects that such a word reaches; a word that differs in one of
  them gives the whole image.
- **A statement that runs again with the id of a change that a file
  carries.** The apply gives a statement that depends on a change the id of
  that change (`rc_enqueue!` in `rc_evaluate_next!`). The check starts by
  the id. So it does not start for a statement that runs again because it
  names a constant with a new value (the id C1):

  ```julia
  const LIMIT = 2                 # the edit: 1 becomes 2 (C1, a file carries it)
  push!(REGISTRY, LIMIT)          # a statement that names LIMIT
  ```

  The code of before the check has this rule. Not examined: which of such
  statements the trial refuses before the apply evaluates them. A way to
  close it, not decided: the check also starts for a statement of a kind
  that a file does not carry by itself.
- **A finalizer that the runtime holds back.** The runtime runs no finalizer
  while a task holds a lock. Such a finalizer runs after the check.
- **A system that is not Linux,** and a process with more than one Julia
  thread: no check, and the whole image.
- **Not tested:** a method of an image of another module that a statement
  deletes. The look for it is built, and no test deletes a method of an
  image.

**A name that leaves: the facts.** The runtime can take an export back: an
export is a mark on one version of a name, with a range of worlds, and
`Base.set_binding_visibility!` (stock Julia 1.14) makes a new version with no
mark. The package calls it now for a name that leaves an `export` line, and
the file of changes carries that as a removal (`rc_remove_name!`). The part
that was not there: which names a statement exported before the edit and
does not export after it. Before the replay of the shown names, the trial
refused such an edit, with the reason "it can export the name, and its
evaluation takes no export back" (`rc_trial_parts!`). It still does so for
an edit with no replay.

One more fact decides where the work is done. When the export mark of a name
goes away, Julia marks as invalid each compiled function that depends on the
name (`jl_module_set_visibility` in `src/module.c`: "clearing it creates a
new partition and invalidates dependent code"). `KernelModule` of projectured
exports the names of each of its sub-modules by its loop. A take back of each
of them in the process of the build makes the build compile again each
function that reaches one of these names through a `using`.

**A name that leaves: the design as built** (2026-12-06; the section "the
replay of the shown names" of `src/record.jl`, with its callers `rc_results!`,
`rc_trial_parts!` and `rc_replay!`). The owner decided the principle on
2026-12-01 ("Yes, design it that way", to the question: before the loop of
`KernelModule` runs again, the build takes back each export of `KernelModule`
that no `export` line of `KernelModule` gives; then the loop runs and gives
the exports of now, and the compare of names finds the name that left). The
points below are the decision of the assistant, and they are proposed.

![A name that leaves](diagrams/name-leaves.svg)

The words. An **export line** is an `export` or a `public` form in the
sources of a module. A module **shows** a name when it exports the name or
makes it public, and a **shown name** is a module, a name and the way
(`RcShown`). To **hide** a shown name is to take that state back
(`Base.set_binding_visibility!` with `:none`). A **statement name** is a
shown name that no export line gives and that comes back when the statements
of the program run again. A **kept name** is a shown name that no export line
gives and that does not come back: the expansion of a macro showed it, or
code that the replay does not know.

```julia
# ClockModule.jl before the edit        # after the edit
export Clock, get_clock_time            export Clock

# before the edit:   KernelModule exports get_clock_time (its loop showed it)
# a load of the edited sources:   KernelModule does not export it
# the apply of before:   the edit is refused, and the build loads the sources
# the apply of now:   KernelModule does not export it, by a file of changes
```

**Why one statement does not own a name.** The first design gave each
statement the names that it shows, with one copy of the process for each
statement. It does not hold for two modules that show each other a name. The
loop of `KernelModule` of projectured lists each module of its package and
the package module, and the package module exports each name of
`KernelModule`. When one of the two statements runs again alone, the other
module still shows the name, and the name comes back. So the replay hides a
name in each module that shows it, and then it evaluates each statement in
the load order: a statement sees the names that the statements before it
showed, as in a load of the sources.

1. **The record, one time for each image** (`rc_shown_record!`). The results
   process runs it at its end, in its copy, when the Julia has the record of
   uses.
   - It compares the names that the program shows with the names that the
     image showed before the process evaluated a statement. The process
     evaluated each statement one more time before, in the loaded program.
     When the names differ, the record is open ("What the replay does not
     see", below).
   - The first replay hides each shown name that no export line gives, but
     not the own name of a module, and evaluates each statement. A name that
     comes back is a statement name. The process shows the kept names again
     by hand.
   - The second replay hides the statement names alone and evaluates each
     statement. The program must show the names of before: no name that
     left, and no new name.
   - The record gets a line `use shown <e|p> <module path> <name>` for each
     statement name, and a line `use replay done <statements> <given> <shown>
     <seconds>`. When a step fails, it gets the line `use replay open <why>`
     and no statement name.
2. **The trial, the first replay** (`rc_shown_start!`). An edit that takes a
   name out of an export line starts it, before the first change, in a copy
   of the copy of the trial. It hides the names of the export lines that
   leave and the statement names of the same name, and it evaluates each
   statement that the edit does not change. A hidden name that does not come
   back leaves by the edit: it is a removal, as the name of the export line
   is. A name of an export line that comes back stays, because a statement
   shows it too, and its removal is dropped (`rc_settle_removals!`). The
   report gets a line `takes <shown name>` or `keeps <shown name>` for each
   one, and the process of the build reads the lines and does the same.
3. **Between the two replays** (`rc_shown_given_back!`). A statement of the
   trial can show again a name that left, because a change of the edit made
   it do so. Its prints are those of before the edit. So the trial makes it a
   statement that differs, and the apply evaluates it again. A candidate
   that is no statement and that shows such a name again is refused.
4. **The trial, the second replay** (`rc_shown_end!`). At the end of a trial
   that no refusal stopped, a copy of the copy hides each statement name of
   the image that the program shows now, and it evaluates each statement. The
   program must show the same names. A name that does not come back is one
   that no statement shows now, and a new name is one that a statement shows
   and the program does not: the edit is refused.
5. **The apply, in the process of the build.** It takes each removal out of
   the program (`rc_remove_name!`, which also takes a public state back), and
   then it evaluates again each statement that differs. The print of a
   statement holds the names of its module. So each statement of a module
   that loses a shown name differs, and the apply evaluates it again.
6. **The file of changes** needs no new item. It carries each removal, and
   the install takes the state back at the start of the program.
7. **The check of the written pages** covers each statement that the apply
   evaluates again, by the rule.
8. **No replay.** The refusal of before stays, with the reason added ("the
   replay of the shown names did not run: ..."): the image has no record, the
   record is open, a module shows a name that leaves as a kept name, the
   process can not fork, a statement throws in the replay, or a name comes
   back in another way.

**What the replay does not see, and its limits.**

- **A kept name.** No replay hides a kept name, because the replay does not
  know who gives it. So a trial has no replay when a module shows a name that
  leaves as a kept name (`rc_kept_shower`), and the refusal of before stays:

  ```julia
  module Extra
  import ..Inner: second_name, @shows
  @shows second_name        # the expansion of the macro exports the name in Extra
  end
  # the edit takes second_name out of the export line of Inner:
  #     the replay can not tell whether Extra still shows the name
  ```

  One case stays open, and it is older than the replay. A name that leaves an
  export line is hidden in the module of the line, also when the expansion of
  a macro in that module shows the same name.
- **A statement that shows other names when it runs again in the loaded
  program.** A statement that lists the names of a module sees, in the
  loaded program, the names that come after it in the load order:

  ```julia
  module Names
  for _m in (GenLow, parentmodule(@__MODULE__))      # the parent shows no name yet at the load
      Core.eval(@__MODULE__, Expr(:export, (s for s in names(_m) if s !== nameof(_m))...))
  end
  end
  export tree25                                      # an export line of the parent, after `Names`
  # the load:    Names does not export tree25
  # the loop again, in the loaded program:    Names exports tree25
  ```

  The record of such an image is open, so an edit that takes a name out of
  an export line is refused as before. The same statement is a fault of each
  build that evaluates it again: for an edit where an exported name comes,
  the apply evaluates it in the loaded program, and the program then shows
  more names than a load of the sources gives. The gate found this with a
  form of the small test project that had such a loop. It is not closed. The
  loops of projectured do not have this form: each one gives the names of
  the load when it runs again.
- **The functions that the hide of a name makes invalid.** It is each
  function that reaches the name through a `using`. This is the work that
  the edit needs, and a load of the sources does the same.

**The method filter and the line table.** A statement that runs again
defines its methods again, and the filter keeps the method of before for the
same code (`rc_method_filter`). The filter stored the line table of the new
definition in the kept method each time, so the word of the line table
differed, and the check has no class for it. The filter now stores a line
table only when its content differs (`rc_same_debuginfo`).

**The tests.** The unit test "the replay of the shown names" runs the record
and three edits on a program with three modules, a loop in two of them, an
export line beside a loop, and a macro that exports a name: names that
leave, a name that an export line of another module gives again, and no
record. It also runs a program with a statement that shows other names when
it runs again (its record is open), and a program where the expansion of a
macro shows a name that leaves (no replay). The unit test "a kept method
keeps a line table with the same content" runs the filter. The unit test "a
copy of a process collects garbage when a replay asks for it" runs a copy
that collects and that runs no finalizer. The gate `changes` has four
cases on the small test project. The module `Kernel` of the application and
its module `Names` show each other the names of the low package and of the
first part package, and the application shows them again. An export line of
the part package that loses a name, and one that leaves, must give a file of
changes, with the names of a session from the edited sources. The same two
edits in the low package run the replay too, and they must give a file of
changes. By point 5, each statement candidate of a module that loses a shown
name runs again, so the two loops of the low package run again. The compile
of the loops writes 18 words of the table of the global roots of the
runtime, and the check accepts them ("The check as it is built").

**The times of a name that leaves** (2026-12-06, our Julia
`1.14.0-beta2.35`, one Julia thread in the process of the changes).

| | the small test project | projectured |
|---|---|---|
| the statements; the shown names that no export line gives; the statement names | 6; 260; 260 | 72; 20,138; 7,718 |
| the record of the image: the two replays, in the results process | 0.07 s | 13.1 s |
| the edit | an export line of the first part package loses a name | `_format_kinds` leaves an `export` line of `ProjecturedKernel.AgentModule` |
| the first replay: names hidden, statement names that leave, time | 4, 3, 0.04 s | 3, 2, 1.06 s |
| the second replay: statement names hidden, time | 257, 0.05 s | 7,716, 6.84 s |
| pages written, words that differ, words not accepted | 210, 359, 0 | 326, 351, 0 |
| from the start of the check to its end, with the evaluations | 76.5 ms | 363.9 ms |
| the trial of the apply, with the two replays | 0.23 s | 26.9 s |
| the process of the changes for the edit, which writes the file | 0.90 s | 32.4 s |
| the build of the edit, wall time | not recorded | 33.4 s |
| the largest memory of the job of the build of the edit | not recorded | 3.8 GiB |

For projectured each build runs alone, in a job of 8 cores with a limit of
16 GiB. The first build takes 471.3 s, and the largest memory of its job is
11.3 GiB. Its results process takes 43.4 s, with the 13.1 s of the record. A
build with no edit takes 2.0 s. The executable of the build of the edit
starts 5 of 5 times (0.32 to 0.35 s), and no module of its image shows
`_format_kinds`: `AgentModule`, `KernelModule` and `ProjecturedKernel` showed
it before.

The build of this edit takes 8.3 s more than the build of the edit where the
name comes (25.1 s, "The times" above): the two replays take 7.9 s.

**The memory of a replay: the collector runs in the copy.** A copy of the
process starts with the collector off (`rc_in_fork`). Each hide of a shown
name allocates about 0.23 MiB that is garbage at once: the hide of the 7,718
statement names of projectured allocates 1.8 GiB. So a replay turns the
collector on in its copy, for the rest of the copy (`rc_collect_in_copy!`):

- A collection wakes each thread of the collector, and a copy has only the
  thread that made it. So the collector goes on only in a process with no
  such thread. A build process has none (`--gcthreads=1,0`).
- A finalizer of the program must not run in the copy, because it would do
  its work a second time there. The call turns the finalizers off before it
  turns the collector on, because the first allocation after that can
  collect.
- Julia keeps the state of the finalizers for each task. When a statement
  of the replay switches to another task and a collection ends there, a
  finalizer can run. This limit is not closed.

The numbers for projectured, with the collector off in the copy and with the
collector on (2026-12-06, each build alone, 8 cores, a limit of 16 GiB):

| | collector off | collector on |
|---|---|---|
| first build: the largest memory of the job | 16.0 GiB, the limit | 11.3 GiB |
| first build: the largest resident memory of the copy of the results process, where the record runs | 12.0 GiB | 3.2 GiB |
| first build: the two replays of the record | 11.0 s | 13.1 s |
| build of the edit: the largest memory of the job | 7.6 GiB | 3.8 GiB |
| build of the edit: the first and the second replay | 0.79 s and 5.8 s | 1.06 s and 6.84 s |
| build of the edit: wall time | 32.3 s | 33.4 s |

The first build of step 11, which has no replay, needs 12.0 GiB for its job.
The build of the edit where a name comes needs 3.4 GiB.

One more build of the edit with the collector on (34.3 s), with a sample of
each of its processes each 0.2 s:

| process | time | largest memory (proportional set size) | of it: pages of its own that it wrote |
|---|---|---|---|
| the process of the changes | 33.6 s | 0.92 GiB | 0.77 GiB |
| the copy of the trial | 28.7 s | 2.87 GiB | 2.46 GiB |
| the copy of the first replay | 0.8 s | 0.62 GiB | 0.21 GiB |
| the copy of the second replay | 6.6 s | 1.67 GiB | 0.36 GiB |
| the copy of before of the check | under 0.2 s | 0.42 GiB | 0.03 GiB |

The largest sum of the processes that live at one time is 3.80 GiB. With the
collector off, the copy of the second replay needed 5.63 GiB, of which
4.15 GiB were pages of its own, and the largest sum was 7.56 GiB.

A probe gave the cause before the change: a process from the image of
projectured hides the 7,718 statement names in a copy of itself. With the
collector off the copy takes 3.1 s and writes 1.81 GiB of pages of its own.
With the collector on it takes 2.3 s and writes 0.08 GiB (54 collections).
When the process holds 3 GiB of live data, the copy with the collector on
takes 5.2 s and writes 0.28 GiB.

Not examined: the collector in the other copies. The copy of the trial
needs 2.87 GiB, and the copy of the results process grows by about 2 GiB
when it evaluates the candidates, before the record.

### 11.7 Decision 5: a process that starts with the image has the project

This section holds a design that the owner chose on 2026-12-01 ("Yes, design
option 1 first"). The assistant proposes its points. Most of its parts exist
for the executable. The parts that are new are not built.

**The problem.** After an edit of a source, stock Julia compiles the edited
package and each package above it again before a process can use them. For
projectured that takes minutes. The executable has a way in seconds: the image
of the first build stays, and a small file holds the edits (the file of
changes). A process that is not the executable has no such way: a test run, a
script, a session, an agent.

```julia
using ProjecturedKernelTest      # after an edit of one kernel function
test_cell()

# stock Julia:        `using` compiles the kernel and each package above it again
# this design:        the process starts with the image; `using` loads nothing;
#                     the function of the kernel has the code of the edit
```

**What the stock loader permits** (`base/loading.jl` of the Julia in use; each
item is stock Julia master). The owner asked for a hook into the package load
of Julia, with the store of this package in place of standard package files.

| place in the loader | what code of a session can do there |
|---|---|
| before a load | A package that is registered as loaded is not loaded again (`Base.loaded_modules`). A package of the system image is registered when the process starts. |
| when no valid cache file exists | Julia calls `Base.CACHE_FETCH_HOOK` before it compiles (pull request #62568). The hook can only put a standard file into a cache folder, and Julia checks that file as each other one. Julia does not call it in a build process. |
| after a load | Julia calls each function of `Base.package_callbacks`, after the `__init__` functions of the package. |
| at any time | `jl_restore_package_image_from_file` restores a standard file from any path and runs no `__init__` function. The program loads its file of changes this way (`changes_load`). |

No hook gives another data format. Julia makes the objects of a program in two
ways only: it evaluates the sources, or it restores a file of its image format.
So a store can decide which files a process gets, and how many. It can not
hold the definitions in a format of its own.

**Two bases.** The edits are in one small file in both. They differ in what
the first build stores and in how a process gets it.

| | one image (option 1) | package files (option 2) |
|---|---|---|
| what `using` does | nothing: each package is in the process from its start | a loader of this package restores the file of each package, then the small file, then it runs the `__init__` functions |
| a process that runs takes it later | no: a process gets its image only at its start | yes, at the first `using` |
| an edit that the small file does not carry | a process that starts from the image of before writes the new image | a normal build of the edited package and of each package above it: the stock writer writes a package file only from a process that loaded the package from its sources |
| what must be built | a command, and tests of this use | a loader, a process of the changes that starts from package files, the build of the packages for the rare edits |

The two do not exclude each other. The owner chose the order: option 1 first.

**The design of option 1.**

![A process that starts with the image](diagrams/image-process.svg)

1. **The base is the image of an application whose dependencies are the
   packages of the project, the test packages too.** `executable_build` makes
   such an image today. A package that a process uses and that the image does
   not hold loads from its sources in each process (point 6).
2. **A process starts with the image**, by the option `--sysimage` of Julia.
   Julia restores the image, so each package of the project is loaded. A
   `using` of such a package finds it loaded: Julia reads no package file and
   checks no source file. The `__init__` function of this package loads the
   small file before the code of the user runs. A probe of a plain process
   on projectured shows the first part (the table below), and the gate shows
   the small file.
3. **One command builds and starts.** It makes the build for the sources of
   now (`executable_build`), and then it starts Julia with the image and with
   the arguments of the user. So the process has the sources of now. The
   standard output of the command is that of the process alone: what the
   build prints goes to the standard error. A process that starts with the
   image and without the command has the sources of the last build, and
   nothing tells it: the image is valid for Julia whatever the sources are.
4. **A process keeps the state of its start.** An edit after the start is in
   the next process.
5. **A process that starts takes the small file of a build, and of its own
   image.** Three faults are possible with one folder of files beside the
   image. A program reads the three files of a small file by their paths, so
   an exchange of the folder between two reads gives it the files of two
   builds. A program that started with the image of before reads its small
   file some time after a new image got the path. And a new image can be
   beside the small file of the image before it. So the folder
   `<image>.changes` holds one folder for each small file, by the identity of
   its image and a number, and a link for each identity to the small file of
   now:

   ```
   <image>.changes/
       1f3a…            a link to the folder of the small file of now
       1f3a….7/         the small file of the build before
       1f3a….8/         the small file of now: Changes.id, Changes.ji, Changes.so
   ```

   A program resolves the link of the identity of its image, and it reads
   the three files from that folder. A small file with no machine code has
   no `Changes.so`: Julia writes no objects for such a package file, and the
   program restores `Changes.ji` alone. A build makes the new folder, and then
   one rename puts the link in place (`changes_put`). The folder of the
   small file before stays, for a program that reads it at that time. Two
   builds can end while one program reads, and the second one removes the
   folder that the program reads. The link names another folder then, so
   the program reads the link again and takes that folder
   (`changes_current`, `changes_load_current`). A failure of a read while the
   link did not change is an error of the file. The program reads no file
   after the stock loader restored the small file, so the rule covers each
   read. A new image gets its place with one rename too, and a process that
   runs keeps the file that it opened. The small files of the image before
   stay until the first small file of the new image.
6. **A package that is not in the image loads from its sources**, with no
   package file. A package file can not serve such a package, and a run
   showed the two faults (2026-12-01, the small test project, a package
   `GenOutsideConstant` with `const AT_LOAD = GenLow.leaf1(3)`):

   ```julia
   using GenOutsideConstant
   GenOutsideConstant.AT_LOAD

   # before the edit:                            29, and Julia writes a package file
   # after an edit of `leaf1`, stock load:        29   (a session of the sources: 35)
   # after the edit, no package file from before: the load fails
   # after the edit, a load from the sources:     35
   ```

   - Julia accepts a package file by the identities of the modules that it
     needs. A module of the image keeps its identity when a small file gives
     it other code. So Julia accepts a package file from before an edit, and
     the process gets the values of before with no message.
   - A build process of stock Julia starts with the image and loads the small
     file. A small file that replaces a method stops it ("Method overwriting
     is not permitted during Module precompilation"), and the load fails.

   So a process with the image of a build sets the stock option of
   `--compiled-modules=no` at its start (`__init__` of this package; the
   owner, 2026-12-01: "Yes, keep that decision"): Julia
   evaluates the sources of such a package in the process, which has the
   edits. The result is that of a session of the sources. The cost is the
   time of the load and of the compile in each process, so a package that a
   process needs often belongs in the project file. The process names each
   such package when it loads it, by a stock callback of the loader
   (`Base.package_callbacks`): only the process knows which packages it
   loads. Julia loads some standard libraries from their package files by
   itself; such a load gets no line.
7. **One build at a time for a store.** The build holds a lock of the system
   on a file of the store, which the system frees when the process ends in
   each way. The start of a process takes no lock.
8. **No change of Julia.**

**The new parts** (the owner, 2026-12-01: "Yes, build the new parts on the
small test project"):

- an application for a project (`project_application!` in `src/project.jl`):
  it imports each dependency of the project file, and its manifest is that of
  the project with each path made absolute, so that no project writes an
  application by hand;
- the command of point 3 (`project_run`, and the verb `run` of the command
  line);
- the small files of point 5 (`src/changes.jl`);
- the load from the sources and the report of point 6 (`__init__` and
  `changes_report_outside` in `src/changes.jl`);
- the gate `test/gates/project_run.jl`: the chain of builds of the small test
  project with a process in place of the executable, where each process
  prints what a session of the sources prints; processes that start while
  builds run; two commands at the same time; a package that is not in the
  image, before the edits and after them.

One test function of projectured in such a process, before and after an edit,
waits for the word of the owner on the machine.

The build of a project is the build of its application (`executable_build`):
a first build makes the app folder and the first image.

**The chain of builds of the small test project** (2026-12-01 13:34, the gate
`test/gates/project_run.jl` in a job with 6 cores on a machine with a load of
4.4 to 5.4). The time of the command is that of the whole process of the
command line: the start of Julia with this package, the build, and the process
that the command starts, to its end. The time of the build is the part of
`executable_build` in it.

| the step | the way of the build | the command | the build |
|---|---|---|---|
| the first build | the first build | 257.7 s | 255.5 s |
| no edit | nothing changed | 2.0 s | 0.55 s |
| the body of a leaf function | a file of changes | 2.7 s | 1.24 s |
| a new function on top of it | a file of changes | 2.4 s | 0.97 s |
| a new global variable | the whole image, from the image of before | 21.7 s | 20.2 s |
| the body of a leaf function, after the whole image | a file of changes | 2.5 s | 1.0 s |
| a package that is not in the image, before the edits and after them | nothing changed; a file of changes | 1.3 s; 1.9 s | 0.3 s; 0.86 s |

- Each process prints what a session of the sources of its build prints.
- A process with no build, after an edit, prints the value of the last build.
- 39 processes started, one each 0.25 s, while 3 builds put new small files.
  Each one has the state of a build, and none fails.
- Two commands at the same time: one build after the other, and each process
  has the sources of now.
- The package that is not in the image: `AT_LOAD` and a call give 28 and 56
  before the edits and 35 and 70 after them, as a session of the sources
  does. The process names the package each time.
- The unit tests (325 checks), the gate of the executable and the gate of the
  file of changes pass with the small files of point 5 and with the option of
  point 6.

A build for sources that did not change after the last small file makes that
file again: 0.86 to 1.0 s here. `executable_build` knows "nothing changed" only
against the image. The option `--no-build` starts a process with no build.

**The start of a plain process on projectured** (2026-12-01; each line is one
Julia process with one thread on a machine with a load of 14; the image is
that of the application of projectured of the last measure, which holds 35
packages of projectured and no small file):

| the process | time of the whole process | largest resident memory |
|---|---|---|
| stock image, `-e nothing` | 0.08 s | 0.16 GB |
| the image of the application, `-e nothing` | 0.94 s the first time, then 0.44 s and 0.45 s | 0.81 GB |
| the image, the project of the application (37 dependencies), a script with a `using` of each dependency | 0.51 s and 0.72 s | 0.86 to 0.88 GB |
| the image, the project `environment/all` (128 dependencies), a script with a `using` of each dependency that the image holds | 0.54 s and 0.55 s | 0.86 to 0.88 GB |

- Each of the 37 dependencies of the project of the application is in the
  process at its start. The `using` of all 37 takes 10 to 17 ms.
- The image holds 39 of the 128 dependencies of `environment/all`. The other
  89 are test packages, example packages and adapters. An image for the tests
  of projectured needs an application with these packages (point 1).
- The image costs 0.36 s and 0.65 GB for each process, against the stock
  image.

**What the design does not know yet.**

- **A small file in a plain process of projectured.** The probe above had an
  image with no small file. The gate shows the load of a small file for the
  small test project only.
- **The code of the tests.** A test calls functions with types that no
  package compiled before. The image holds that code only when the workload
  of the build runs the tests or names their calls. If it does not, each
  process compiles it again at its start.
- **A process that measures the lines that run.** The compiled code of an
  image has no such counters. A tool that selects tests by the lines that
  they reach must be checked against this.
- **The memory that processes share.** A process has 0.81 GB resident at its
  start for projectured. How much of it two processes share is not measured.
- **The cost of a build for sources that did not change** on projectured. A
  small file for a new body of a kernel function took 6.8 s there
  (2026-11-26), so each command after an edit can cost that time again.

## 12. Where to find things

| what | where |
|---|---|
| the live numbers | `STATUS.md` in this worktree (not tracked) |
| the plan, with each measured fact | `contrib/reactive-compiler/plan/pending/test-project-builds.md` on the branch `merged-next` of the Julia fork |
| the list of the Julia changes | `documentation/design/julia-changes.md` |
| the design of the parts and of the install | `documentation/design/compile-apart.md` |
| the design of a link of package files | `documentation/design/linked-products.md` |
| the writers and the provider | `src/write_parts.jl`, `src/provider.jl`, `src/apart.jl`, `src/store.jl`, `src/codec.jl` |
| the loaded process | `src/loader.jl`, `src/child.jl` (the apply), `src/replay.jl` (the trial and the checks, in a fork), `src/reach.jl` (the candidates that an edit can reach), `src/server.jl` |
| the image of a loaded process, written by the process (`image_write`) or by a fork of a process that stays (`image_save`) | `src/image.jl`; the gate `test/gates/fork_image.jl`; the measure `bench/fork_image.jl` |
| the one command for the executable | `src/executable.jl`; the gate `test/gates/executable.jl` |
| the file of changes | `src/changes.jl`; the gate `test/gates/changes.jl`; the first build `bench/changes_base.jl`; the probe that came before it `documentation/study/probes/changes` |
| the test project, its edits and its history | `bench/generate.jl`, `bench/edits.jl`, `bench/history.jl`, `bench/description.jl`; section 13 |
| the measures of how real it is | `bench/shape.jl`, `bench/history_mix.jl`, `bench/reach.jl` |
| the runs of a history | `bench/history_run.jl` (each change), `bench/land_run.jl` (before a land) |
| what the console shows while a build works | `src/progress.jl` (the reports of a child process, the stage that runs, the two forms of the output); the details file `build.log` of the build state |
| the memory of a build | `src/memory.jl` (the memory log of each process of a build, off by default); the measure `bench/build_memory.jl` and its record `bench/record/build-memory-medium.tsv` |
| the harness and its guard | `bench/run.jl`, `bench/guard.jl`, `bench/reactive.jl` |
| the merged branch, as built | `contrib/reactive-compiler/doc/architecture.md` on the branch `merged-next` |

## 13. The test project

The test project is the program on which a change of this package is measured
before projectured. It is generated: a seed and a size give the same files on
each version of Julia. It has the shape and the history of real code, measured
against projectured, so that a change that is fast and correct on it has a good
chance on real code. The plan
`plan/done/the-test-project-has-the-shape-and-the-history-of-real-code.md` holds
each measure and each decision.

### 13.1 The model

`bench/generate.jl` makes a model of the project first and prints the files from
it. A model holds packages, a package holds files and units, and a file holds
forms. A form has a shape, a name and the parameters of the shape, and it names
each other definition that it uses, so the model knows who calls whom. A shape has
two rules side by side: the text of the form, and the value of a call of the
function that it defines. So the generator writes the expected value of each test
from the model alone, with no run of the project.

### 13.2 The packages and their roles

| Role | Packages | What it holds |
| --- | --- | --- |
| low | `GenLow` | the core chain, the wide functions, the macro `@node`, the walk over a tree, the table that each package fills at its load, the loops that run at the load |
| middle | `GenMid` (and `GenMid2`) | units that call the low package |
| part | `GenPart1` to `GenPart4` | units that call the low package, a middle package and parts before them |
| application | `GenApp` | the session of use, the frames, the stack trace, the walk over one tree of each package, the C entry |

Each package has a test package (`GenLowTest` for `GenLow`) with one part for each
unit. The size `small` is 5 packages with 6 units each, and `medium` 8 packages
with 12 units each. A unit is two files: the nine kinds of code that matter for the
parts (types, generic functions, chains of inlined functions, closures, keyword
arguments, generated functions, macros, constants, methods for a package below),
and three types by the macro with their methods of the wide functions and
functions that call earlier ones. The core chain is 16 functions of the low
package, each of which calls the next; a caller takes its top in one of two choices
of a callee, and the small inlined functions of each unit call it, so an edit of
the chain ends a large part of the code, as an edit of the reactive cell of
projectured does.

The generator writes `description.toml`: the packages in load order with their
roles, files, units and test parts, the application and its entries, and the
targets of an edit. Each tool and each gate takes these names from it
(`bench/description.jl`).

### 13.3 The edits and the history

An edit is a function that changes a model (`bench/edits.jl`): 43 named edits of 21
kinds, each with the kind that a count of a history gives it. An edit keeps the
project valid: a function that leaves gives each caller another callee, and each
line of names and each call of the tests follows. `gen_apply_edit!` applies an edit
by its name to a folder.

`bench/history.jl` writes a git repository: the project as the first commit, then
commits with edits by the kinds and the counts of the last 400 source commits of
projectured. The edits of a commit take their places in one package and first in
one unit. The first 21 commits hold each kind, the medium size adds a part package,
and some commits take back the one before them.

### 13.4 How real it is

| Measure | projectured | `small` | `medium` |
| --- | --- | --- | --- |
| Methods among the top-level forms | 67 % | 68.6 % | 68.8 % |
| Function names with one method | 86 % | 95 % | 95 % |
| The widest function | 382 methods | 90 | 288 |
| The longest chain of packages | 10 | 6 | 9 |
| Changed forms in a commit, median | 10 | 9 | 9 |
| The largest reach of one function | 16.9 % | 13.3 % | 15.0 % |
| Places that end more than 1 % of the code | 1.14 % | 2.44 % | 0.55 % |

The tools: `bench/shape.jl` (the forms, from the syntax trees), `bench/history_mix.jl`
(the kinds of edit of the commits), and `bench/reach.jl` (the code of the callers
that an edit of each place ends, read from the lists of callers of Julia). Run the
reach tool in a process of its own: it counts each piece of code that its process
compiled.

### 13.5 The runs

**For each change of the compiler** (`bench/history_run.jl`, the history of
`small`): a process loads the project at a commit and applies each commit after it,
runs the workload, and gives the store the new parts. A commit that the apply does
not take starts a new process. Beside these processes, a fresh process for each
commit loads its sources, 2 at a time, and the two digests are compared when the
chain ends. Each row has the times, the new code and the peak of the process and of
the job. The run ends with the exit code 1 when a commit is not equal to its fresh
load. The limit: one step under 5 s and the whole run with the generation of its
history under 5 minutes, on 4 cores with 4 GB.

**Before a land** (`bench/land_run.jl`, the history of `medium`, a budget of 30
minutes): the two ways of each change, then the package files of each commit with
stock and with parts, then the executable of each commit with stock and with the
one command of this package. The package files take half of the time that the two
ways leave, and the executables the rest. A pair of builds after the first one of
its phase starts only when the longest pair before it can end in the phase. A task
of the run reads the memory of each process once a second. Each build has the peak
of the job, as the sum of the proportional sizes of its processes, and the largest
resident size of one process. Each step of the one command has its own peak. The
run ends with the exit code 1 when it passes its budget.

**The record of a run** (`bench/record.jl`): each of the two runs writes its
measures into `summary.tsv` in its work folder. With `--record <file>`, the run
compares them with a stored record and ends with the exit code 1 when one measure
is worse than the record by more than its tolerance: a time 1.25 times the record,
a peak 1.15 times, a time against stock in the same run 1.10 times, and a count not
at all. A stored record holds the worst value of each measure of the runs that were
accepted. The run of each change then ends with the comparison only, because the
record holds the count of the commits that are not equal. A time and a peak of the
record belong to the machine of the accepted runs, so on another machine store a
record first. The records are in `bench/record/`.

### 13.6 The commands

From the folder of this package, with the Julia of this package:

```
julia bench/generate.jl <folder> 1 small
julia bench/history.jl <repository> 1 small 30
JULIA_LOAD_PATH=<folder>:@stdlib julia bench/check_project.jl <folder>
julia bench/check_edits.jl <work folder> small 4
julia bench/check_history.jl <work folder> <repository> 4
julia bench/shape.jl <folder> <folder>/GenLow/src <folder>/GenMid/src
julia bench/history_mix.jl <repository> 30 ':(glob)*/src/*.jl' ':(exclude,glob)*Test/src/*.jl'
julia --threads=1 bench/reach.jl <folder> <out folder> bench/reach_generated.jl <folder>
julia --threads=1 --project=. bench/history_run.jl <work folder> <repository> --record bench/record/each-change-small.tsv
julia --threads=1 --project=. bench/land_run.jl <work folder> <repository> --record bench/record/land-medium.tsv
julia bench/record.jl --store <record> <work folder 1>/summary.tsv <work folder 2>/summary.tsv ...
julia --threads=1 --project=. bench/build_memory.jl <work folder> --record bench/record/build-memory-medium.tsv natural
```

Run each one in a job of `bounded-run`: the run of each change with 4 cores and
4 GB, the run before a land with 8 cores and 24 GB, the memory of a build with 8
cores and 16 GB. Give `check_project.jl` and
`reach.jl` a depot of their own (`JULIA_DEPOT_PATH=<depot>:`): they load the
generated packages, and Julia writes the package files into the first folder of the
depot path.
