# One compiler server serves each process of a machine

> **Status (2026-12-06): an analysis, in discussion. Nothing is decided.** The owner gave the
> idea on 2026-12-06 and asked for this record: "I want to further discuss this, nothing is
> decided yet, we just analyse". The first analysis had a coordinator with a loaded program
> for each version; the owner set it aside the same day (section 1). The analysis is the
> assistant's. A number "R…" is a requirement of `documentation/requirements.md`. A section
> (§) is one of `docs/architecture.md`, unless a line names another document. "The long-term
> design" is section 12 of
> `plan/pending/an-agent-gets-a-cheap-cycle-and-a-user-gets-a-fast-application.md` in
> projectured-julia.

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

The shape, after the first analysis (the owner, 2026-12-06): "I don't really like the
coordinator, I would really want to have a single compiler server which would share its
compiled functions with other processes. This memory is shared as read only with the other
processes, it's only the compiler server which writes this. The module issue could be solved by
having an extra level of indirection, so different versions of the same module can live in the
same compiler server. We can modify Julia for this. Let's explore this idea"

## 2. The shape

```
  worktree A ─┐                        ┌─▶ a test of A     maps the code, read only
  worktree B ─┼─▶  the compiler server ─┼─▶ a probe of B    maps the code, read only
  main ───────┘    one process: each    ├─▶ the application maps the code, read only
                   version of the       └─▶ the store: the files of the code
                   program, the only
                   writer of the code
```

- **The compiler server** is one Julia process of the machine. It holds each version of the
  program that a request named, and it is the only process that compiles and the only writer of
  the code and of the store.
- **A client** is each other process: a test, a probe, an agent, the application. It holds its
  own objects (its definitions), and it maps the machine code of the server read only.
- **The store** holds the code in files, so the code outlives the server, and a client maps the
  same pages as each other client.

Three things must be designed: the versions in one process (section 3), code that other
processes map (section 4), and what a client does (section 5).

## 3. The versions in one process: the indirection

Today one process holds one version of a module, because a package has one module object and
`Base.loaded_modules` maps its identity to that one object. Three forms of the indirection:

| | **A. A world for each version** | **B. A copy of each changed module and of each module above it** | **C. A context of a version for each name** |
|---|---|---|---|
| the idea | Julia already keeps old definitions for old worlds: a method has the first and the last world in which it is seen, a name has a partition for each range of worlds, a code instance holds for a range of worlds. So a version is a world. The server moves to a new version by the apply of the difference, and the old worlds stay. A request for a version infers and compiles at its world. | Each version has its own module objects for each changed package and each package above it, under one identity. A version is a map from the identity of a package to its module object. | Each name of the program is a slot, and a version maps each slot to its definition (decision 4 of the long-term design). Two versions share each equal definition. Dispatch, names and code hold for a set of versions. |
| a branch | A version that branches from an older one gets a new world: the apply goes from the newest version to it. A code instance holds for one range of worlds, so the server infers it again; the store gives the machine code with no LLVM. | natural | natural |
| the change of Julia | small: compile for a given world; the apply exists | a load under a version (`require`, `loaded_modules` for each version) | the largest: the dispatch, the caches of the compiler, the invalidation and the partitions of names by version, not by world |
| the memory of the server | each difference that it applied, and nothing leaves (section 6) | the cascade: an edit of the kernel of projectured copies most of its 124 packages | the sum of the differences |
| what it does not separate | a mutable object: a `push!` of one version goes into the list that each version shares | a method that a version adds to a function and types that all versions share (piracy) | a mutable object, as A |
| against R1, R22 | some of its changes can go upstream | | far from upstream, as the 4,600 lines of the merged branch (§7.6) |

The proposal of the assistant: A first, as the probe P1 of section 9, because it needs the
least of Julia and its one hole (a mutable object) is a hole that §11.6 already finds: the check
of the written pages sees each word that a statement wrote.

## 4. Code that other processes map read only

A piece of machine code serves each client only when it holds nothing of the process that made
it:

- **Relocatable code.** The server compiles in the form of an image: a call to another function
  and each type, constant or name go through a table of slots, as the parts of today do
  (`jl_emit_objects`, change 1). JIT code of the normal form holds the addresses of objects of
  its process, so no client can use it.
- **Private tables, shared code.** Each client fills its own slot tables with its own objects, and
  the code pages stay clean: the load writes nothing into them. Today `jl_install_objects` copies
  a part into private memory; a mapped form is new.
- **Files of the store.** The server writes code into files and does not change a file after
  that. A client maps a file read only and executable, so each client of the machine shares its
  pages, and the code outlives the server. The server can delete a file that a client still
  maps: Linux keeps the file while it is mapped.
- **Packs.** Linux allows about 65,000 mappings for a process by default, and projectured has
  127,000 parts (§11.3). And a small part wastes the rest of its page. So parts go in packs; the
  grain of a pack is open.
- **Each code has its key.** A literal object with no key can not go through a slot: 17 of the
  32,198 functions of the executable of the test project have one (`docs/julia-changes.md`).
- **The tables for unwind and for the debugger** of a pack are registered in each client
  (change 27 for unwind).

## 5. A client

- **Its definitions** come from an image of its version (a bundle), and from the lowered forms of
  the names that differ (the long-term design, decision 8, rule 4). With the image format of
  upstream (JuliaLang/julia #64840), most pages of an image need no correction at the start, so
  clients share them too (R16).
- **At a first call** the runtime of the client asks the server for the code of the method
  instance at its version, maps the pack, fills the slots, and runs. A call to a callee with no
  code goes through a stub that asks again. This is the hook "the question to the system at the
  first call" of decision 8 of the long-term design. A client with no compiler (R10) works this
  way.
- **Its own code.** A test that defines a method, an `eval`, a session at a prompt: the server
  does not know this code. The client runs it in the interpreter, or compiles it itself, or sends
  it to the server as a version of its own. Open.
- **Updates** (R14). The server knows the version of each client that asked to follow, so it
  gives it the whole difference, and the client applies it with the full or the weaker promise.

## 6. What one process must solve

1. **Nothing leaves.** Julia keeps the methods, the types and the code of old worlds; nothing
   frees a world. So the server grows with each version that it ever held. The ways: a change of
   Julia that retires the worlds that no client uses, or a new server that takes over from the
   store and the images, from time to time. Not measured (probe P4).
2. **One point of failure** (R28). The top-level code of each worktree runs in the server. The
   trial runs an edit first in a copy, so an edit that crashes or hangs is refused before the
   server runs it. A crash after the trial stops each request of the machine; the server starts
   again from the store, and a client keeps the code that it mapped.
3. **Threads and the fork** (R5). The server compiles on many threads, and the trial forks. A
   fork is safe today only with one Julia thread (§11.4). A change of Julia can stop each thread
   at a safe point and fork there; the copy then has one thread, which is enough for a trial.
4. **The collector.** One heap with each version, and a full collection stops each request. Not
   measured.
5. **A product of one version** (scenarios 1 and 2). The image writer writes the whole heap of a
   process, so an image from the server would hold each version. It needs a writer of the
   program of one world, or the writers of today, which take the parts of the server.
6. **A mutable object of the top level** (form A of section 3). A form of one version that writes
   into a shared object changes it for each version. The check of the written pages (§11.6)
   finds such a write; the server then refuses that version, or keeps it apart.
7. **Requests of many versions at the same time.** The apply moves the newest world. Requests at
   older worlds can run beside it, if inference at an old world does not wait for the apply.

The difficulties of the first analysis that stay: the package files that stock Julia loads (the
build ids of the cascade, the absolute paths of the sources, the output mode for a whole
process), keys that do not depend on a process (the names of closures, §11.5), the time of a
first call through the server (R26), more than one build of Julia on a machine, the tools of
Julia with mapped code (R33), Linux (R32), and trust: one user on one machine.

## 7. The requirements

| better | why |
|---|---|
| R9, R34 | One process sees each request: one compile for equal requests. |
| R16 | Each client of the machine maps the same code pages. |
| R4 | No loaded program for each worktree: one heap, and equal definitions once (forms A and C). |
| R10, R15 | A client asks at its first call, and it needs no compiler. |
| R14 | The server knows the version of each client. |
| R3 | The server stays warm, and a version near another one is one apply away. |
| R8, R25, R29 | One writer of the store, which knows what the clients map. |

| harder | why |
|---|---|
| R28 | One process, and the code of each worktree runs in it. |
| R4 | Nothing leaves the server (section 6, point 1). |
| R5 | The trial forks a process with many threads. |
| R1, R22 | Each form needs changes of Julia; form C the most. The switch plan has the decision D3 of the owner: a Julia "minimal, so we can easily update to upstream changes". |
| R26 | A first call goes through the server. |

## 8. Against the long-term design

| decision | this idea |
|---|---|
| 5, rule 5: one compiler serves each process | the same |
| 7: one store for each machine, a value is mapped, not copied | the same |
| 11, rule 2: one system process, the only writer of the store | the same |
| 6, rule 2, and 11, rule 3: one loaded program for each worktree; a change makes a new loaded program from a copy of the nearest | other: one process holds each version |
| 4: a version maps each slot to its definition | form C of section 3 is this decision inside the runtime |

## 9. Probes that would answer the open points (proposals)

| | probe | what it answers |
|---|---|---|
| P1 | On the small test project: load version 1, apply version 2, then version 3 that branches from version 1. In the one process, infer and compile functions of each version at its world, and compare each with a fresh load of that version. | form A of section 3, and its holes |
| P2 | A second process maps a part from a file read only, fills its own slots, and runs it. Then 4 such processes: the proportional size of their code pages. | section 4, and R16 |
| P3 | A process with no compiler asks a server for the code at a first call. | section 5; P4 of the long-term design |
| P4 | The memory of a server over the history of the test project (`bench/history_run.jl`), with each version kept. | section 6, point 1 |

## 10. Open points for the discussion

1. The form of the indirection: A, B, C, or a mix (A first, C later).
2. The code of a client: mapped packs, and the grain of a pack.
3. The code that a client makes itself.
4. Scenarios 1 and 2: who writes an executable and package files of one version.
5. When the server is down: a client keeps what it mapped; a new client waits, or uses its own
   compiler.
6. The memory that never leaves: retire worlds in Julia, or a new server from time to time.
7. Where this analysis goes when it is decided: into the overview plan, or into the long-term
   design in projectured-julia.
