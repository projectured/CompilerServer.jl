# One compiler server: where a run process gets its version

> **Kind:** study · **For:** developer · **Status:** snapshot 2026-12-11; a study of the source, with one measure on the kernel of projectured-julia; nothing is built · **Stands on:** [information-flow.md](../../design/information-flow.md)

The owner proposed one compiler server for all projects and all worktrees of a
machine. The server holds each version of each program, and it shares the pieces
that the versions have in common. It runs no code of a project. A test or an
application runs in a process that the server makes for one version.

The map of the information flow says what a version is: a set of tables that
name pieces, and a piece holds no version. Julia does not keep a program in this
form. This study finds where the runtime of Julia keeps the version. Then it
names what must change so that one server can hold many versions and make a run
process for each.

The study read the source of Julia (`julia-compiler-server-1.14`, which is
1.14.0-beta2 with the changes of this package) and the source of this package.
It changed no code of Julia and no code of this package. It has one measure of
its own, the first probe near the end. Each other number comes from an earlier
measure, and the text names that measure.

## The answer

- **The world number can not select a version.** A world range is one interval
  on one line of numbers. The versions of many worktrees make a tree.
- **Julia keeps the state of a version in the objects that versions must
  share.** A method, a method instance, a code instance, a binding and a module
  each hold world numbers or lists that are true for one version. So a set of
  live tables for each version in one process needs a move of this state out of
  five kinds of object.
- **The stock tables are enough when one process holds one line of versions.**
  Then the tree of versions is a tree of processes. The server keeps a version
  as a base and a list of changes, and the process of the version applies the
  list. The copy-on-write of `fork` shares the tables between a version and its
  parent. This form needs no change of the dispatch of Julia.
- **Four parts are the same work for each form, and they are the larger
  part:**
  - the run process with its threads;
  - the pieces as shared objects with shared code;
  - the stop of a change at an equal summary;
  - one server for all trees.
- **Types need no change.** A type cache holds no world number.
- **The first probe gave the number that was not known.** It applied one edit
  to the kernel of projectured-julia with the stock runtime. The apply writes
  20 MB for a method with few callers, in 17 ms. It writes 57 MB for a low
  method, in 39 ms. A compile of the ended code in the same process adds 1.2 to
  1.5 GB. So the process of a version must not compile.
- **The probe H1 showed that a holder can get a version by a load.** A compiler
  child wrote a file of changes, and a holder loaded it in 11 to 45 ms, with no
  evaluation and no compile. The holder then had 32 to 72 MB alone, and its
  test parts had the memory and the time of the parts of its parent. The plan
  of the probes has the numbers.
- **The probe H2 showed that a holder can load on a holder.** A holder that
  loaded one file made a compiler child, and a copy of that holder loaded the
  file of the child in 35 ms. Two holders with one parent share what the parent
  holds, and nothing of their loads.
- **The probe H3 showed that a fork can belong to the process that asked.** The
  fork got the terminal, the folder, the arguments, the environment and the
  memory limit of a small client, with no change of Julia. The mechanism takes
  3.5 ms. A section below has the results of H2 and H3.
- **The probe H4 showed that a fork can start threads.** With a change of Julia
  of 212 lines, a fork of a process with one thread starts its threads in
  0.2 ms. 1,000 of 1,000 forks ran tasks on 4 threads, and each of the 90 parts
  of the kernel suite of projectured-julia passed in a fork with 2 + 1 threads.
  A section below has the results.
- **The probe H5 removed the cost of the leaf cache with no change of Julia.**
  A parent that empties the leaf cache of the dispatch before its freeze takes
  1.8 ms for it. Then the apply of a small edit in a copy writes 0.5 MB in place
  of 20.0 MB, and a load writes 19 MB less. A section below has the results.
- **The probe H6 showed that the whole tree works, and where it does not scale.**
  Three worktrees at three points of the history each ran 10 kernel parts after
  a change, at the same time. At rest the tree has 0.7 GB where the cycle of
  today has 3.8 to 3.9 GB. After a small change it gives the results in 2 s,
  where the cycle of today needs 14 to 15 s. But after a medium and a large
  change it needs 61 and 137 s, where the cycle of today needs 12 to 17 s,
  because its compiler child compiles all the stale code. A section below has
  the results.
- **The probe H7 made the tree beat the cycle of today in each measure.** Its
  compiler child marks only the calls that the parts need, from a record of
  each part, and Julia compiles them one time, at the exit. The edit to the
  last result takes 2.0 / 7.0 to 7.1 / 7.7 to 8.0 s, where the cycle of today
  needs 14.2 to 14.9 / 14.0 to 14.4 / 12.0 to 16.5 s. The peak of the memory
  is 1.9 to 2.0 GB, where it is 4.8 to 4.9 GB. A section below has the results.
- **With a sample of 10 parts of the platform suite, the tree also beats the
  cycle of today in each measure.** Each compiler child infers the marked
  instances on 16 threads before the exit. The edit to the last result takes
  8.4 to 8.5 / 17.9 to 18.0 / 46.3 to 46.9 s, where the cycle of today needs
  56.4 to 63.3 / 26.1 to 56.0 / 113.9 to 119.2 s. The peak of the memory after
  the edit is 5,485 to 5,497 MB, where it is 12,033 to 12,370 MB. A section
  below has the results.
- **Five improvements together make the tree better than that.** The edit to
  the last result takes 2.0 to 2.1 / 17.5 to 18.0 / 34.6 to 35.1 s, and a setup
  after the first takes 13 s. A count shows that a stop of a change at an equal
  summary would leave 87 method instances to compile for the large change, in
  place of 13,514. A section below has the results.
- **The owner proposed a tree of holders,** where a holder only loads from the
  store and forks, and the compiler is a child that writes the store. It
  removes two of the hard parts, and the first probe supports it. A section
  below has the analysis.

## The design that this study stands on

The owner gave these answers on 2026-12-11.

1. One server serves all projects and all worktrees. It starts from a base
   image. It parses, holds the program objects, prints code, compiles, and reads
   and writes the store. It runs no code of a project.
2. Each change of an agent makes a version at once. The server prepares the
   version at low priority. A request for a run gives it high priority. The
   server drops the work of a version that a newer version replaced.
3. A fork of the server expands the macros in one batch, evaluates the
   constants, and does the type inference. Its results come back as pieces.
4. A run process takes three things from the server, read only: the base image,
   the pieces, and the tables of its one version. It does not take the work
   memory, the threads or the open files of the server.
5. A run process has its own threads, because the two projects use threads.
6. The server prepares the compiled code before the run, from a record of the
   signatures that each test part needs. Each compiled piece goes to disk. A run
   process compiles only as a last resort.
7. The fork that made a version stays as the process of that version. Each test
   part is a copy of it. A version with no process starts again from the server.
8. The disk holds everything. The memory of the server is a cache.
9. The first design serves the tests of the agents. The live update of an
   application comes later, and this study names what blocks it.

## The tables that a run process needs

A run process needs four tables for its one version. Each table names pieces
that many versions share.

| Table | From | To |
| --- | --- | --- |
| dispatch | the types of a call | a method |
| code | a method and its argument types | a piece of compiled code |
| names | a module and a name | a value, a type or another name |
| references | a callee, a global or a type that a piece names | an address in this process |

## Where Julia keeps the version today

All paths are in `src/` of the Julia tree, if the text does not say otherwise.

### Methods and dispatch

- A process has one method table: `jl_method_table` is a macro for
  `internal_global.method_table` (`julia_internal.h:246`). `gf.c` names it 33
  times. `Core.methodtable` is the same object, bound once at the start
  (`builtins.c:3193`), and the Julia code of the compiler names it.
- A process has one counter, `jl_world_counter` (`gf.c:37`). Each task holds a
  world number, and 259 lines of `src/` read or set it.
- An entry of the table has a first and a last world (`julia.h:1047`). A method
  has `primary_world`, `dispatch_status` and `interferences` (`julia.h:439`).
- A dynamic call reads only this table (`gf.c:5527`, `gf.c:5574`). A cache of
  4,096 call sites compares the world of the task with the range of its entry
  (`gf.c:5633`).
- An insert takes the next world by itself (`gf.c:4204`). The caller can not
  give the world.
- An insert writes into other methods. It adds the new method to the
  `interferences` of each method that it intersects (`gf.c:4112` to `4130`). It
  sets `dispatch_status` on method instances (`gf.c:1943`, `gf.c:2299`).
- Some functions take a table as an argument: `jl_matching_methods`,
  `jl_gf_invoke_lookup_worlds`, `jl_method_lookup_by_tt`, `jl_method_def` and
  `jl_method_table_insert`. The compiler can look in an overlay table first.
  The dynamic call takes no table.

### Code

- A method instance holds the list of its code instances in `cache`
  (`julia.h:511`). A code instance has a first and a last world and an `owner`
  (`julia.h:561` to `569`).
- The run takes the first code instance of the list that passes three tests
  (`jl_method_compiled_callptr`, `gf.c:4368`). It has the owner `nothing`, its
  range holds the world of the task, and it has compiled code.
- A method instance holds the list of its callers in `backedges`. When a method
  changes, `invalidate_code_instance` (`gf.c:2508`) sets the last world of each
  caller, and of the callers of each caller, with no limit of depth.
- The walk does not compare summaries. A caller ends when its callee ends, also
  when the new callee has an equal return type and equal effects.
- A code instance stores the questions of its inference in `edges`. Only the
  load of an image asks them again (`Compiler/src/reinfer.jl`).
- The `owner` keeps the results of another compiler apart. A dynamic call never
  takes a code instance with another owner, so the owner can not select a
  version.

### Names

- A binding has one `value` for all worlds, and a chain of partitions
  (`julia.h:934` to `977`). Each partition has a first and a last world. A
  constant, an import and the type of a global are in a partition.
- A read gives the world: `jl_get_binding_partition(b, world)` (`module.c:554`).
- A module holds its bindings, its `using` list with world ranges, and the list
  of the methods that the runtime scanned for names.
- A definition replaces the partition for the next world, under the lock of the
  counter (`jl_replace_binding_locked`, `module.c:1974`). Then the runtime ends
  the code that read the old partition.

### Types

- A type name and its caches hold no world number.
- A `struct` with other fields makes a new type with a new type name. The old
  type stays, with its values and its code. An equal definition keeps the old
  type (`jl_f__equiv_typedef`, `builtins.c:3017`).
- So all versions can share the type objects as they are.

## Way 1: the world number selects the version

All versions are in the tables of the server. Each version has a world number,
and a run process sets the world of its tasks.

It does not hold for a tree. Take two worktrees with the versions A1 and B1, and
then A2. A method that only A has must be visible in A1 and A2 and not in B1.
One interval can not say that, in any order of the three numbers.

To make it hold, each world range becomes a set of versions. That changes:

- the entries of the method table, the code instances and the partitions;
- the `using` lists and the cache of call sites;
- the 86 lines of the compiler that name `WorldRange`.

The fast path of `dispatch_status` for the latest world goes away. The insert
must take a version from its caller.

Way 1 also keeps the stock walk, which ends all callers. I do not propose it.

## Way 2: a table for each version

### Form 2a: live tables for each version in the server

The server holds a method table, a table of code and a table of names for each
version, as objects of the runtime. A run process sets one pointer to the tables
of its version.

**What is there.** The pointer of the method table is one variable. The lookup
functions take a table. A child that sets the pointer has one table, so the
dynamic call needs no change.

**What blocks it.** The objects that the versions must share hold state of one
version:

| Object | State of one version |
| --- | --- |
| method | `primary_world`, `dispatch_status`, `interferences` |
| method instance | `cache` (the code), `backedges` (the callers), `dispatch_status` |
| code instance | the first and the last world |
| binding | the chain of partitions, `backedges` |
| module | the bindings, the `using` list, the list of scanned methods |

Two answers exist, and each has a cost.

- **Move the state into the tables of the version.** Then each reader of these
  fields changes. Counts of the lines that name a field, as an order of size:
  `max_world` 52 in `gf.c`, 33 in `module.c`, 16 in `staticdata.c`; `backedges`
  12, 10 and 18; `dispatch_status` 19 in `gf.c`. The writer and the loader of
  images change too.
- **Give each version its own objects of these kinds.** Then a version costs
  memory for each method and each binding of the program, not for the change.

The stock insert changes a table in place. So the server also needs a table
that a new version can extend with no copy of the whole table. `Core.methodtable`
stays bound to the first table, and 16 lines of Julia code name it.

### Form 2b: stock tables in the process of the version

No process holds two versions. The tree of versions is a tree of processes:

```
server ─ project base ─ version of a worktree ─ test part
```

- The server holds the source objects, the pieces and, for each version, the
  list of its changes from a base. It holds no live table of a project.
- A project base holds the program of one project at one commit. It is a
  process, or an image that a process loads. A worktree starts from it, so its
  list holds only the changes of its branch. This level is a proposal of the
  study.
- A fork of the server becomes the process of a version. It applies the list
  with the stock runtime. This is the fork that expands the macros and evaluates
  the constants.
- A test part is a fork of the process of its version.
- The next version of the same worktree is the next world in the same process.
  That is the one case where a line of worlds is correct.

**What is there.** All of the dispatch, the tables and the worlds, with no
change. The copy-on-write of `fork` shares each page of the tables that the
change did not write. This package writes the changes of a process as a file
that a program with the first image loads (`src/changes.jl`). It runs work in a
fork (`rc_in_fork`, `src/replay.jl:1806`).

**What it costs.**

- A process of a version that waits holds only the pages that it wrote.
- A version with no process starts from the server by an apply of its list. The
  time grows with the list, so a long branch needs a new base at some time.
- The stock apply ends all callers of a changed method, and each entry of the
  leaf cache of the dispatch. Each write of a last world makes a page private.
  The first probe measured 20 and 57 MB for one edit of the kernel.
- The collector of a child must not write the pages of its parent. The Julia
  branch `gc-freeze` has a change for this (142 lines, not landed).

### The three forms

| | Way 1, with sets | Form 2a | Form 2b |
| --- | --- | --- | --- |
| Change of Julia for the version | each compare of a world, in C and in the compiler | the state of five kinds of object, the table, the images | none |
| Start of a test part | a fork | a fork | a fork: 6 to 33 ms (1) |
| A change | an insert by the server | an insert into a new table | a stock apply: 0.4 to 9 ms for one edit (2) |
| Memory of a version | the new objects | the new objects and the new part of the tables | the pages that the apply wrote: 20 to 57 MB for one edit (4) |
| A version with no process | set a number | set a pointer | apply the list of changes: 1 to 2.5 ms for one edit (3) |
| A live switch in an application | the stock apply | blocked, see below | the stock apply |

1. The start of a copy of a process that held the kernel suite or a platform
   sample of projectured-julia (copy-writes, 2026-12-10).
2. The evaluation of the changed expression in the test project of `bench/`
   (probe of a file of changes, 2026-11-23). It has no compile in it.
3. The restore and the check of a file of changes for one edit in the same
   probe. A list of many edits is not measured.
4. One edit of a method of the kernel of projectured-julia, in a copy of a
   process that holds the compiled code of the kernel tests (the first probe,
   2026-12-11). The process compiles nothing.

## The parts that are the same for each form

### The run process

- **A fork of a process with threads.** The child has one thread. No code in
  `src/` handles a fork: no `pthread_atfork`, and no call of `uv_loop_fork`.
- **The quiet point.** A lock that another thread held stays locked in the child
  for all time. A thread that the collector stopped can hold such a lock, for
  example the lock of the JIT (`jitlayers.cpp:395`). So a stop of the world is
  not enough. The parent must fork when each other thread sleeps in the
  scheduler. A process of a version that waits for a request is in this state.
- **Threads in the child.** `jl_start_threads` (`threading.c:962`) runs once,
  at the start. A thread record of the parent stays in the child with its heap,
  and no thread runs it. Julia needs an addition that gives each record a new
  thread, and starts the threads of the collector and the thread for signals
  again. The probe H4 took the other way: the parent has one thread, so the
  child has no record with no thread, and it starts new threads.
- **What this package does today.** `rc_fork_handle` (`src/replay.jl:1680`)
  needs one Julia thread. The child opens its own handle to the memory of the
  JIT (`rc_own_jit_memory!`).
- **The other way.** A new process maps the base image and the pieces from
  files. It shares them through the page cache, not through the server. It
  needs no quiet point.
- **The memory of a new process.** At its start it has 33 MB outside the image
  with the stock system image, and 59 MB with the image of the IDE of
  omnet-julia. With no prelink of the image it also writes 93 MB or 702 MB of
  the image. These numbers come from `/proc/self/smaps` on 2026-12-11, and no
  document stores that measure. Section 11.7 of the architecture has the time
  of a start.

### The pieces as shared objects with shared code

- **A region that only grows.** The runtime knows the objects of an image by an
  address range (`image_tree`, `staticdata.c:195`). A second image adds a range
  while the process runs (`staticdata.c:5262`). So a region of pieces can be a
  set of ranges whose objects the collector does not free and does not move.
- **A region that many processes map.** A file map is shared with no copy of the
  page tables at a fork. A process maps the new end of the region when it needs
  a piece from it.
- **Code.** A part of this package is an object file. A call to another part
  stays a symbol, and a value is a slot (Julia changes 1 and 3). The install
  links the part into the private memory of the JIT (`jl_install_objects`). Code
  that many processes share must reach a callee through a slot, and the slots
  are the table of references of a version. This is not there.
- **Keys.** The name of a part has the settings, the place of the method, the
  argument types and the return type (`apart_part_name`, `src/apart.jl:835`). It
  is not a key of the content, so two versions of one function need a second
  part of the name.

### The stop of a change at an equal summary

The measure P5 found that one commit of the kernel ended the typed code of
41,164 callers. More than 99.9 % of them came out equal. The stock walk ends
them all in each form. So each form needs an insert that takes the list of the
code that ends from the server, in place of the walk. The server computes the
list from the stored questions (`edges`) and the summaries. This insert is not
there. The record of what an evaluation used is there (`jl_set_use_record`,
Julia change 26).

A study of the source of Julia names the four parts that the insert needs, and
the ways for each part: [equal-summary](equal-summary/README.md). The stored
`edges` are not enough for an exact list: they do not say how a caller used a
callee. A safe rule over the stored data keeps about 80 % to 99 % of the code
that a change ends, for the four changes of the platform sample.

A third probe made the stop in the tree of holders, with a compiler that writes
a trace of its reads. For the large change, 922 of 49,837 method instances get
new code. Its last result comes 18.1 to 18.2 s after the edit, against 35.4 to
35.5 s, and the peak of memory after the edit is 2,793 to 3,129 MB, against
5,613 to 5,889 MB. The proof that the kept code is correct is open. An audit
of each place that reads a callee found five doors, and probes show two of
them. Rules over the stored data close four doors in the stop. A change of
Julia closes the fifth, a call with the old method instance of a changed
method: a caller of the current world gets the current code. With it, the
stop keeps the same code, and the last result of the large change comes 18.3
to 18.5 s after the edit. The change is on a local branch of the fork,
`current-code`.

The exit of a compiler child was then the largest part of the time of the large
change: one partition of LLVM held one large test function and took 5.83 s on
one thread. A change of Julia on the local branch `image-levels` gives each
function of an image the level of its module, as the JIT does, and the tree
gives the module of the tests level 0. The last result of the large change then
comes 14.6 to 15.1 s after the edit, in place of 18.8 to 18.9 s with the rules
of D6, D7 and N6, and the parts give the same results
([holder-tree](holder-tree/README.md), "The exit of a compiler child").

The part `test_file_workload` then ended last after the medium and the large
change, with 5.6 s, and it waited for about 90 % of that time. A step of a
workload waited for 0.25 s of quiet. Now it waits until one look sees the
window quiet (projectured-julia, branch `workload-waits`, not landed). The part
then takes 2.4 to 2.6 s. The last result comes 5.1 to 5.3 s after the medium
change and 11.3 to 11.4 s after the large change, in place of 8.3 to 8.5 s and
14.6 to 15.1 s, and the parts give the same results. A shorter tooltip delay
in the window of a workload changed the code that the workloads run, so the
workload keeps the defaults ([holder-tree](holder-tree/README.md), "The waits
of a workload").

### The server

- `serve(socket)` (`src/server.jl:118`) is one server for one source tree. A
  server for all trees is not there.
- A fork returns a result through a pipe (`rc_in_fork`). A fork that returns
  pieces to the store of the server is not there.
- The store keeps the record of an inference result, with no typed code
  (`apart_entry`, `src/apart.jl:1312`). The server needs the typed code to
  inline a callee with no new inference.
- The record of the workload is one list for a package. A record of the
  signatures for each test part, in the order of need, is not there.

## What blocks a later live switch of the version

A live switch moves an application that runs to the next version.

- **Form 2a blocks it.** A change of the table pointer is not safe while other
  threads run, and the cache of call sites compares worlds, not tables.
- **Way 1 and form 2b do it with the stock apply** in the process of the
  application. The list of changes and the pieces come from the server. The
  load of a file of changes into a program is there, in 1 to 2.5 ms for one edit.
- **In each form, a task keeps its world.** The application needs a point in its
  loop where it takes the latest world.
- **In each form, a changed `struct` is a new type.** The values of the old type
  stay. A switch needs a conversion of this state, and no form gives one.
- **In each form, the region of pieces must grow** in a process that runs.

## The tree of holders

The owner proposed this on 2026-12-11, in two steps, and confirmed how this
study reads it. The plan `the-probes-show-whether-a-tree-of-holders-holds.md`
has the probes that try it.

```
root holder               the base image and the store, mapped
└─ holder of a commit     a fork of a holder, and a load from the store
   └─ holder of a worktree
      ├─ compiler child   applies a change, infers, compiles, writes the store, exits
      ├─ test part        runs, sends its result, exits
      └─ application
```

- A holder has one thread. It maps the base and the store, it loads, and it
  forks. It never evaluates a definition and it never compiles.
- A compiler child, a test part and an application can be a fork of a holder at
  each level.
- A holder of a commit or of a worktree is a fork of a holder, and a load of the
  difference from the store.

This is form 2b, where a load takes the place of the apply. It replaces answer 7
of the design above: the fork that makes a version does not stay.

**What it removes.**

- The quiet point. A process that forks has one thread. Only a leaf has threads.
- The work memory at a fork. A holder has none.
- The memory of a compile. A compiler child gives it back when it exits.
- The life of a node. A node can stop at any time, because its children keep
  their pages. Its parent and the store make it again.

**What it needs.**

1. A load that is fast and writes little. The stock insert wrote 20 to 57 MB
   for one edit in the first probe.
2. A piece that is ready after a map. Sharing goes only down the tree: two
   holders that load the same piece share its file pages, and not what the load
   writes. Today the install links code into private memory.
3. A key of the content of a piece. With the name of today, a piece of one
   version can go to another version by error.
4. A freeze of the heap of each holder before it forks (`jl_gc_freeze`). One
   full collection in a copy wrote 321 MB of the pages of its parent, and 12 MB
   with a frozen parent (copy-writes, run F1).
5. Threads in a leaf. Julia starts the threads that run tasks only in
   `jl_start_threads`, at the start of a process (`threading.c:1027`).
6. A fork that belongs to the process that asked for it. The fork gets its
   terminal, its environment, its arguments and its limits from the holder. A
   small launcher must pass them.

**Proven by the probe H2.** A load on a holder that loaded before. The holder
must put the module of each file that it loads into the list of the loaded
modules, as the stock loader does for a package. The file of changes of this
package did not do that, because it was made for one file on a first image.

**With no answer yet.** A piece holds addresses. After a restart of the root
holder, the base image and the store must get the same addresses again, or the
pieces need a form that can move.

## The first probe: what the apply of a change writes

The probe is the script of the copy-writes study, with one more measure. Its
rows are in `record/kernel-apply/` of that study.

A memory number of this study counts 1,024 kB for 1 MB.

1. A process A holds the kernel tests of projectured-julia, with one thread. It
   compiled the recorded list of calls, and it has 1.70 GB of its own.
2. For each of two edits, a copy of A evaluates one method definition again,
   with the same text. It compiles nothing. This is the stock apply.
3. For each edit, another copy of A applies the edit, and then it compiles the
   ended code again.

| | `Base.show` of a cell | `Base.getindex` of a cell, a low method |
| --- | --- | --- |
| the time of the apply | 17 ms | 39 ms |
| the copy has alone after the apply | 20.1 MB | 57.1 MB |
| entries of the leaf cache that end | 48,451 | 48,451 |
| code instances that end | 10 | 4,448 |
| the compile again in the same process | 15.5 s | 94.1 s |
| that process has alone after the compile | 1.19 GB | 1.54 GB |

What the result says:

- **The apply is cheap in time and not small in memory.** A version costs 20 to
  57 MB for one edit, when its process only applies.
- **One store pattern is 19.6 MB of each apply.** The insert of a method ends
  each entry of the leaf cache of the dispatch and makes the cache empty
  (`invalidate_leafcache`, `gf.c:3151`). For the edit with 10 ended code
  instances this is 95 % of the pages. A change of Julia can remove it. The
  study did not examine that change.
- **The compile must not be in the process of the version.** It costs 20 to 60
  times the memory of the apply, and it stays in each copy of that process.
- **The text of the two edits is equal to the old text.** The stock runtime
  still ends 4,448 code instances and compiles for 94 s. An insert that takes
  the list of the ended code from the server ends none of them.

Not measured: two versions at the same time, and a test part in a copy of a
process that applied an edit and did not compile. Such a part compiles the ended
code that it needs, until the store gives it.

## The probes H2 and H3

The plan of the probes has the full tables. The rows of H2 are in
`record/kernel-chain/` of the copy-writes study, on the branch `copy-parent`.
The probe H3 is in the folder `client-fork` of this study.

**H2, the chain.** A is the parent with no edit. B is a copy of A that loaded
the file of the first edit. A compiler child of B wrote the file of the second
edit, and C, a copy of B, loaded it.

| the load of the second edit, a low method | in C, on B | in a holder on A |
| --- | --- | --- |
| the load | 35.4 ms | 44.7 ms |
| code instances of the file that are valid after it | 4,669 of 4,674 | 4,669 of 4,674 |
| compile in the holder | 0 ms | 0 ms |
| the holder has alone after the load | 48.8 MB | 71.1 MB |
| entries of the leaf cache that the load ends | 32 | 8,210 |
| a part of the holder, alone: median | 28.3 MB | 28.2 MB |

- The second load writes 22 MB less. The first load made the leaf cache
  empty, so one load in a chain pays for the leaf cache, and no load below it.
- The compiler child of B costs the same as the compiler child of A: 124 s,
  and 1.2 to 1.3 GB alone.

**H2, two holders with one parent.** Two copies of A each load one file. The
table gives the pages that each of the two has alone at the same address.

| the two files | equal content | other content | only one has the page alone |
| --- | --- | --- | --- |
| the first edit, two times | 29.7 MB | 0.3 MB | 0.0 MB |
| the second edit, two times | 58.4 MB | 9.7 MB | 0.0 MB |
| the first edit and the second edit | 22.1 MB | 7.6 MB | 0.3 MB and 38.2 MB |

- A load writes the same pages in each holder: 86 to 99 % of the pages are
  equal. So two holders that need the same file must be the copies of one
  holder that loaded it. The tree gives that with no change of Julia.
- Two holders with different files each pay 22 MB that are equal. 19.4 MB of
  that is the leaf cache. A parent whose leaf cache is empty removes it.

**H3, a fork for a client.** A small client sends its three standard files and
its facts to a holder over a socket. The fork of the holder takes them, and
moves into the control group of the client.

| | |
| --- | --- |
| a fork that only exits: from the start of the client to its end | 3.5 ms |
| a test part with 61 checks: to its first output, to its end | 31 ms, 37 ms |
| the same part, when the fork compiles the code of its output | 138 ms, 150 ms |
| a fork that takes 3 GB for a client with a cap of 1 GB | the kernel stops it at 1 GB, and the client exits with 137 |
| the holder after that | 313 MB as before, and it serves the next request |

- A fork must open its own memory in the place of the file through which the
  compiler of Julia writes machine code. With no such step, the fork writes
  into the holder.
- A fork must have standard streams with no event loop, or an event loop of its
  own. The recorded calls must hold the code for that stream type.

## The probe H4

**A fork that starts threads.** The branch `fork-threads` of our Julia adds two
functions for a child of `fork`. `jl_reinit_forked_child` gives the child its
own files for the event loop, a signal listener, its own file for the code of
the compiler, and new random states. `jl_start_more_threads` then starts the
threads of the two pools with the stock thread function. The probe is in
[fork-threads/README.md](fork-threads/README.md).

| | |
| --- | --- |
| `jl_reinit_forked_child` in a child, the median | 0.1 to 0.3 ms |
| `jl_start_more_threads` for 2 + 1, 4 + 1 and 8 + 1 threads, the median | 0.15, 0.18 and 0.29 ms |
| 1,000 forks, one at a time, each with 4 + 1 threads and 16 tasks | 1,000 pass; 22.3 ms for one, from the `fork` call to its end |
| 1,000 forks, 8 at a time | 1,000 pass |
| the memory that a fork has alone after the start of 2 + 1 threads | 1.2 MB, and 0.2 MB with no new thread |
| each of the 90 parts of the kernel suite in a fork with 2 + 1 threads | 90 pass: 5,607 checks pass, 0 fail, 0 give an error |
| 8 forks at a time that use the event loop, with the call and without it | 40 of 40 pass, and 10 of 40 pass |

- The parent must have one thread and no thread of the collector. The child
  starts no thread of the collector, so its collection runs on one thread.
- The pools of the fork must be those of a usual worker. A worker with
  `--threads=2` has 2 threads of the default pool and 1 interactive thread.
- libuv of Julia has no `uv_loop_fork`. The change does that work with two
  internal functions of libuv.
- A fork takes the environment of the client. So the client of a test part must
  run in the environment of its worktree.

## The probe H5

**A parent with an empty leaf cache.** The insert of a method that shadows a
cached method instance ends each entry of the leaf cache and empties the cache
(`invalidate_leafcache`, `gf.c:3151`). Each entry is small, and the entries lie
in many pages. So a copy that applies an edit or loads a file writes about
19 MB for them. With the option `--empty-leaf` of the copy-writes probe, the
parent does one such stock insert before its freeze. Then each copy finds an
empty cache. The probe is in
[../copy-writes/README.md](../copy-writes/README.md).

| | with no empty step | with the empty step |
| --- | --- | --- |
| the empty step in the parent | | 8,210 entries to 0, 1.8 ms |
| the apply of an edit that makes the code of 5 method instances stale: a copy has alone | 20.0 MB | 0.5 MB |
| the apply of an edit that makes 1,898 stale | 37.3 MB | 18.8 MB |
| the load of the file of the first edit: the time; the holder has alone | 11.0 ms; 31.6 MB | 4.4 ms; 12.8 MB |
| the load of the file of the second edit | 41.2 ms; 71.3 MB | 35.0 ms; 52.9 MB |
| two holders with different files: pages of equal content, each alone | 22.5 MB | 3.3 MB |
| the 10 test parts in a copy of the parent: median alone; time | 28.6 MB; 1,526 ms | 29.6 MB; 1,493 ms |

- A holder must empty its leaf cache right before its freeze. A load empties it
  too, but the code that the holder runs after the load adds entries again.
- What the apply and the load write now grows with the code that the edit makes
  stale.
- A copy fills its own leaf cache. A small test part has 0.4 to 0.9 MB more
  alone for it.
- The empty step frees pages of the parent: the freeze keeps 42 MB fewer pages
  that hold a live object.

## The probe H6

**The whole tree against the cycle of today.** Three worktrees of
projectured-julia start at the point B0 (`main`), at B1 (a commit on B0) and at
B2 (a commit on B1). At the same time, each gets a small, a medium or a large
change of method bodies of the kernel, and runs 10 kernel parts again. The
stock way gives each worktree a test session of today with Revise. The server
way is a tree: a root holder R at B0, a holder for B1 and for B2, and a holder
for each worktree, each a fork and a load of a file of changes. The probe is in
[holder-tree/README.md](holder-tree/README.md). Each cell gives two runs:

| measure | stock way | server way |
| --- | --- | --- |
| the edit to the last result: small / medium / large change | 14.9 / 14.4 / 16.5 s and 14.5 / 14.1 / 12.3 s | 2.0 / 61.5 / 137.2 s and 2.1 / 60.8 / 137.4 s |
| the sum of Pss when the worktrees are ready and no part runs | 3,909 and 3,782 MB | 707 and 683 MB |
| the peak of the sum of Pss after the edit | 4,870 and 4,946 MB | 4,648 and 4,177 MB |
| the processor time of the setup / after the edit | 130 / 58 s and 128 / 53 s | 296 / 376 s and 292 / 374 s |

- Each of the 120 parts in a fork of a holder passed. A chain of two loads,
  forks at each level, and three compiler children at the same time work.
- One more worktree costs 60 to 80 MB at rest in the tree, and 1.0 to 1.5 GB in
  the cycle of today.
- The compiler child compiles each method instance that the change makes stale:
  529 for the medium change, 2,618 for the large one. The parts need much less.
  After one large change, the 10 parts in one fork compile 176 to 197 calls in
  10 to 12 s. The cycle of today compiles only what a part calls.
- A compiler child makes the peak of the memory of the tree. Its memory goes
  back when it exits.

## The probe H7

**A compiler child that compiles only what the parts need, one time.** The owner
said on 2026-12-12 that the tree must beat the cycle of today in each measure.
The code of H6 showed two causes of its slow edit. Its compiler child called
`precompile` outside the mode of a build, so the JIT made machine code at once,
and the exit made it again. And it compiled all the stale code. The compiler
child of H7 gives the changes to Julia first, which sets the mode of a build.
Then it marks each call of a record of the parts whose method instance has no
valid code, and the exit infers and compiles the marked instances one time, on
all the cores of the job. A record of the calls of each part is made once at
B0, by a fork for each part with `--trace-compile`. The probe is in
[holder-tree/README.md](holder-tree/README.md). Each cell gives the range of
the runs:

| measure | stock way | server way, H7 |
| --- | --- | --- |
| the edit to the last result: small / medium / large change | 14.2 to 14.9 / 14.0 to 14.4 / 12.0 to 16.5 s | 2.0 / 7.0 to 7.1 / 7.7 to 8.0 s |
| the three worktrees ready | 41.4 to 41.5 s | 12.0 to 12.3 s |
| the sum of Pss when the worktrees are ready | 3,630 to 3,909 MB | 548 to 566 MB |
| the peak of the sum of Pss: setup / after the edit | 3,725 to 3,957 / 4,780 to 4,946 MB | 1,201 to 1,219 / 1,893 to 1,960 MB |
| the processor time: setup / after the edit | 128 to 130 / 53 to 58 s | 26 to 28 / 37 to 40 s |

- The compiler child of the large change marks 170 method instances, in place
  of 2,618 stale ones, and needs 7.0 to 7.2 s and a peak of 1.2 GB, in place of
  136 s and 3.9 to 4.3 GB.
- The record of the 10 parts takes 11 s, 40 s of processor time and a peak of
  2.1 GB, once for a commit of `main`. With it in the setup, the tree still
  beats the cycle of today.
- The smallest margin is the processor time after the edit: 37 to 40 s against
  53 to 58 s.

## The platform sample (step 4 of H6)

**The run of H7 with 10 parts of the platform suite.** The points, the
worktrees and the changes are those of H6. The platform depends on the kernel,
so the same changes make more code stale, and the parts call much more code.
The run needs three more things:

- R prepares the code of the parts through a compiler child whose base and
  target are B0, and loads its file. The 10 parts compile 11,391 different
  calls, and one thread can not compile them in R before the freeze.
- Each compiler child infers the marked instances on 16 threads before it gives
  the changes to Julia, because the exit of a build infers on one thread. The
  exit finds the inferred code in the cache and only makes the machine code.
- The exit makes the machine code on 8 threads, which lowers the peak of the
  memory.

The probe is in [holder-tree/README.md](holder-tree/README.md). Each of the 240
runs of a part passed. Each cell gives the range of the two runs of the way:

| measure | stock way | server way |
| --- | --- | --- |
| the edit to the last result: small / medium / large change | 56.4 to 63.3 / 26.1 to 56.0 / 113.9 to 119.2 s | 8.4 to 8.5 / 17.9 to 18.0 / 46.3 to 46.9 s |
| the three worktrees ready | 284.6 to 285.4 s | 108.2 to 108.3 s |
| the sum of Pss when the worktrees are ready | 8,585 to 8,625 MB | 773 to 1,174 MB |
| the peak of the sum of Pss: setup / after the edit | 8,613 to 8,625 / 12,033 to 12,370 MB | 6,858 to 6,989 / 5,485 to 5,497 MB |
| the processor time: setup / after the edit | 946 to 951 / 301 to 388 s | 468 to 470 / 240 to 242 s |

- The preparation child of R makes the largest peak of the tree: 6,697 to
  6,839 MB for 56.6 to 56.8 s. R holds 677 to 679 MB alone after the load.
- The record of the 10 parts takes 141 s, 462 s of processor time and a peak of
  7.4 GB, once for a commit of `main`. With it in the setup, the tree still
  beats the cycle of today, but with a small margin: 249 s against 285 s, and
  932 s of processor time against 946 s.
- The smallest margins after the edit: the processor time, 240 to 242 s against
  301 s, and the medium change, 17.9 to 18.0 s against 26.1 s.
- In the cycle of today, a session needs 56 to 63 s after a change of one
  method, because one part compiles 37 s again.
- The sample is 10 of 302 fast parts. The server way runs on the Julia of the
  branch `fork-threads`, and the stock way on the Julia of today.

## The improvements of the platform sample

**Seven improvements of the run of step 4, each with one probe.** The plan is
`the-tree-of-holders-needs-less-time-and-memory.md`, and the probes are in
[holder-tree/README.md](holder-tree/README.md). Each run is the tree of step 4
with plain folders for the worktrees. Each cell gives the range of its runs:

| measure | stock way (step 4) | the tree with no improvement | the tree with five improvements, a later setup |
| --- | --- | --- | --- |
| the edit to the last result: small / medium / large change | 56.4 to 63.3 / 26.1 to 56.0 / 113.9 to 119.2 s | 8.7 / 17.9 to 18.0 / 46.5 to 47.6 s | 2.0 to 2.1 / 17.5 to 17.7 / 34.6 to 35.0 s |
| the three worktrees ready | 284.6 to 285.4 s | 108.3 to 108.7 s | 12.5 to 13.2 s |
| the peak of the sum of Pss: setup / after the edit | 8,613 to 8,625 / 12,033 to 12,370 MB | 6,833 to 7,007 / 5,518 to 5,550 MB | 3,047 to 3,273 / 5,730 to 5,846 MB |
| the processor time: setup / after the edit | 946 to 951 / 301 to 388 s | 464 to 467 / 240 to 242 s | 23 / 199 to 202 s |

- **The files of the holders stay on disk.** A new root process loads the files
  that the compiler children of another run wrote, in 0.4 s for the root. So a
  setup after the first takes 13 s in place of 108 s. The first setup after a
  commit takes 84.5 s with the improvements.
- **Only the reached parts run.** A compiler child lists the parts with a
  recorded call whose code the change ended. The small change reaches none of
  the 10 parts, the medium one 6, the large one 10.
- **The level 1 of optimization, and each core for the machine code,** take the
  compiler child of the large change from 39.5 to 40.5 s to 28.4 to 28.8 s. The
  parts run as fast as before.
- **All the parts of a worktree at one time** take 5.7 s in place of 6.3 s.
- **Inference with the collector off is not usable:** the child of the large
  change took 12.9 GB after 7 s. The collector has one thread in a child and
  takes about half of the inference time.
- **The medium change gains nothing.** One piece of the work of LLVM takes 6.8 s
  of its child, and the build of an image does not split it.
- **The count for the stop at an equal summary:** the large change ends the code
  of 13,514 method instances. 85 are instances of the changed methods, and 2
  hold inlined code of one. A stop would leave these 87 to compile, where the
  child writes 49,755 code instances today. The count is a lower limit.
- The sum of Pss at rest, 2 s after the last worktree is ready, is 904 to
  929 MB.

## The probes that this study proposes next

- The proof that the code that the stop keeps is correct. The study
  [equal-summary](equal-summary/README.md) has three probes: a count, the jump
  from old machine code to new machine code, and the stop in the tree of
  holders with a record of the compiler. Its check of the kept code is not
  exact with the stock compiler. Its audit of each place that reads a callee
  found five doors and five places that are not sure. The rules for four
  doors and two places are in the stop, and a change of Julia closes the
  fifth door. Two more places have a check in the stop, and the passes of LLVM
  have a read and a probe. A read of the places that the audit did not read
  found two more doors: a macro in a generated body (D6), and a copy that a
  pass of LLVM makes for an atomic modify in an image (D7). Their rules, and
  the rule of one more case that was not sure (N6), are in the stop and in two
  more local changes of the compiler. With them, each probe gives the result
  of stock, and the stop keeps the same code as before them.
- Collector threads in a compiler child, which need a change of Julia.
- A split of one large function for the work of LLVM, and the level 0 for the
  code of the product.
- A compiler child that does not mark again the 187 calls that no file gives an
  entry point, and that leaves out the code that the root compiled with the JIT.
- The whole platform suite, and the suites of the domains, in the tree.

## Not examined

- How a method cache fills in a child, and how many pages that writes.
- The time of a fork of a server that holds many gigabytes of work memory.
- A method that an edit deletes, and a change of `using`, `import` or `export`,
  in a list of changes.
- How the server keeps its work objects apart from the pages that a fork takes.
- The time of an apply of a long list of changes.

## The sources

Four surveys of the source, each checked against the files at the lines that
this document names:

- this package: the store of parts, the install, the fork, the server;
- Julia: methods and dispatch (`gf.c`, `julia.h`, `julia_internal.h`);
- Julia: code instances, names and types (`gf.c`, `module.c`, `builtins.c`,
  `Compiler/src`);
- Julia: threads, a fork and the objects of an image (`threading.c`,
  `scheduler.c`, `staticdata.c`).
