# The changes of Julia, one at a time

> **Kind:** why · **For:** developer · **Status:** current · **Stands on:** [tour.md](tour.md)

This document explains each change of the modified Julia: the fault of stock Julia that makes
the change necessary, what the change does, and what it gives in numbers. The reader knows the
internals of the stock compiler. [tour.md](tour.md) gives the problem and the whole design.
[julia-changes.md](julia-changes.md) is the reference: it lists each change with its files,
its lines and its commits.

## The chain of the branches

![The chain of the branches of Julia](diagrams/tour-branches.svg)

The modified Julia is a chain of branches on the tag `v1.14.0-beta2` of upstream. Each branch
stands on the branch before it.

| branch | size | what it gives | state |
| --- | --- | --- | --- |
| `compiler-server-1.14` | 37 commits, 2,394 lines added | machine code as parts, the file of changes, the use record, equal bytes | in the fork; the package needs it |
| `gc-freeze` | 1 commit, 142 lines | a heap that no later collection writes | in the fork; not merged |
| `fork-threads` | 1 commit, 212 lines | a child of `fork` that is a process of its own, with threads | local |
| `read-trace` | 3 commits, 344 lines | each code instance records what it took from each callee | local |
| `current-code` | 1 commit, 194 lines | a caller of the current world never runs a replaced body | local |

Two rules shape each change. A change is made only where the runtime alone can do the work. A
change is small, so that upstream can take it and so that it follows a new version of Julia.
The logic that uses a change is in the package.

The sections below follow the chain. The first branch has three groups of changes.

## Part 1: machine code as parts (`compiler-server-1.14`)

The picture shows the three entry points of this part and the store of the package between
them.

![The flow of a code part](diagrams/tour-parts.svg)

### 1.1 One function becomes one object file

**The fault of stock.** Stock Julia makes machine code in two forms only. The JIT writes code
into the memory of one process, and no other process can take it. The writer of a package file
or of an image sends all the code of the package through LLVM as one unit. It writes one
object. So the smallest unit of machine code that can be used again is a package. One changed
function sends each function of its package through LLVM again.

**The change.** A new entry point, `jl_emit_object`, takes a list of inferred code instances.
It makes their machine code in the form of an image, and it returns one relocatable object
file:

- Each reference to a Julia object goes through a slot, as in an image.
- A call to a function of another object stays a symbol. The caller of the entry point gives
  the name of each function, so the package decides what a name means.

A second entry point, `jl_emit_objects`, makes many objects in one call. LLVM runs on many
threads, and all the objects share one map of names.

**The effect.** A unit of machine code now exists for one function. The package calls it a
code part. The emit of the code parts of one system image takes 143.5 s for 30,809 parts on 12
threads. One call for each part took 593.2 s for 38,788 parts.

### 1.2 A process installs objects with no compiler

**The fault of stock.** A process that runs gets machine code only from its JIT, or from a
package file that it loads whole. It has no way to take the code of one function from a file.

**The change.** `jl_install_objects` links a list of objects into the JIT of the process. It
fills their slots and gives each code instance its entry point. No inference and no LLVM run.

**The effect.** A test of Julia compiles two functions as two objects with a call between
them. A new process installs them, calls them, and compiles nothing. No product uses this
entry point yet. It is the base for a process that takes code from a store at its first call.

### 1.3 A writer takes machine code from parts

**The fault of stock.** The writer of a package file or of an image has one source of machine
code: its own LLVM run over all its code.

**The change.** With `jl_set_code_parts`, a process names a provider. At the end of its
inference, the writer gives the provider the list of its code instances. The provider answers
with an object file for each function that it has. The writer sends only the other functions
through LLVM, links all the objects, and writes the file.

- The file has the stock format, and the stock loader reads it.
- The writer loads the provider by name only when it calls it. The call leaves no root and no
  code of the provider in the file. Before this rule, each package file with parts needed
  CompilerServer.jl at its load.

**The effect.** A build after an edit of a leaf function compiles 21 functions in place of all
the functions of three packages. The processor time is 4.12 s, where stock needs 7.37 s.

### 1.4 Four small changes make the parts usable

Each of these changes removes one cost that appears only when an image has one object for each
function:

| the fault | the change | the effect |
| --- | --- | --- |
| The image holds the table of the parts as data that it does not need. | The writer keeps the table as a root for the time of the write only. | The image of the test executable goes from 244.9 to 230.7 MB. |
| Each function and each slot of a part is an exported symbol. | They are hidden symbols. | The image has 8 exported symbols, as in stock, and not 136,581. |
| Each object has its own copy of the helpers for 16-bit floats. | The image has one copy. | The image goes from 230.7 to 211.0 MB. |
| The debug information names each source file by its absolute path. | It names a file relative to its package (`jl_set_image_source_paths`). | Two worktrees give equal objects. Before, 841 of 1,627 parts named the folder of the worktree. |

The last row matters most. A code part is useful to another worktree only when its bytes do
not name the folder that made it.

### 1.5 One unwind entry for all the objects of the JIT

**The fault of stock.** The JIT registers the unwind tables of each object that it links.
The unwinder walks one entry for each object. With stock use, the count is small. A process
that installs one object for each function has tens of thousands of entries, and each throw
walks them.

**The change.** All the objects of the JIT share one entry for the unwinder.

**The effect.** A throw through 223 frames in a process with 80,000 compiled functions takes
0.37 ms. It took 269.86 ms. The fault is also in stock Julia for a process with much code
from the JIT, and upstream has the issue #65482 for it.

## Part 2: an edit as a file (`compiler-server-1.14`)

### 2.1 A package file carries a method of a module of an image

**The fault of stock.** A program that is built as an image gets a new image for each edit.
For the image of the small test project, about 200 MB, the save takes 10.2 s and the link
3.8 s. For the image of projectured-julia, about 1 GB, the save takes 29 s and the link 14 s.
A small package file with only the changes is the fix, and a stock package file almost
can do it. But the load of a package file makes a method active only when the writer listed
it. The stock writer lists the methods of the modules of its package. An edit adds a method to
a module of the image, and the writer does not list it. After the load, the program gives the
old result.

**The change.** The process names the methods that it added to modules of an image
(`jl_set_session_methods`). The writer puts them in the list of the methods that the load makes
active. The change has 24 lines.

**The effect.** The file of changes: a stock package file of one module that holds the new
methods of an edit, their code instances and their machine code. An edit of an executable
takes 0.6 to 1.8 s, where a whole image takes 19.6 to 21.0 s.

### 2.2 The runtime records what an evaluation uses

**The fault of stock.** An edit of a function can change the result of a top-level expression
whose text did not change. Examples are a macro that calls the function at its expansion, and
a constant whose initial value comes from the function. Julia has no record of what the
evaluation of a top-level expression used. The trace of the dispatch does not help: it marks a
method instance one time, and only at a miss of the cache. Of 1,002 calls at one call site
that ran before, it marked 0. Of the 108 macros that such expressions of a test project
expand, it marked 0. With no record, the names in the source text
are the only bound, and that bound is weak. In projectured-julia, an edit of one kernel
function reaches 2,468 of 2,565 such expressions by name.

**The change.** While a process sets a holder (`jl_set_use_record`), the runtime adds an entry
for each decision that it makes for the code that runs:

- the method instance that the lookup of a call finds,
- the binding that the interpreter reads,
- the module whose names a call lists,
- the type of a query of the methods of a function.

The fast path of a dynamic call has no new instruction. The test is on the slow path of the
lookup.

**The effect.** One process records one time what each such expression uses. After an edit,
an expression is evaluated again only when the edit touches an entry of its record. For the
kernel edit above, 1 expression is evaluated again in 0.5 s. Without the record, 2,468
expressions take 11.0 s of a build of 17.9 s.

### 2.3 The table of the global roots is visible

**The fault of stock.** When a top-level statement with a side effect runs again, the package
must prove that the file of changes carries each write of the statement. It reads the pages
that the process wrote and finds the owner of each changed word. The definition of a method
adds each string of its body to the table of the global roots. The package could not tell a
word of that table from the data of the program. So it did not accept such a word, and the
build made a whole image.

**The change.** The list of the table and its hash index are exported variables. The change
has 7 lines.

**The effect.** For one edit of projectured-julia, the build takes 27.4 s. It took 171.4 s.

## Part 3: equal bytes for equal inputs (`compiler-server-1.14`)

**The fault of stock.** Two stock builds of the same sources do not give the same bytes. In a
small sample, two writes of one package differ in 2,110 of 47,258 bytes of the `.ji` file. The
causes are of four kinds:

- **An order that comes from addresses.** Four orders follow the addresses of objects: the
  work list of the code generator, the frame slots of the collector, the numbers of the global
  slots, and three tables of the image.
- **An id that comes from an address.** The object id of a mutable object is a hash of its
  address, and the image stores it.
- **A random or a clock value.** The low half of the build id of a module is random.
- **A byte that the process did not set.**
- **A memoized fact of a type.** One build computed it before the save, and the other build
  did not.

**Why equal bytes are necessary.** Three parts of the design stand on them:

1. **The guard.** A build after an edit must give the bytes of a whole build of the same
   sources. A compare of the bytes then tests each incremental mechanism at one time, with no
   knowledge of the mechanism.
2. **The build id from the content.** Julia holds each package file above a changed package to
   be stale, because the build id of the changed package is new. With an id from the content,
   a package whose bytes did not change keeps its id.
3. **Reuse by content.** Two worktrees and two machines can share a file only when equal
   inputs give equal files.

**The change.** Eleven small changes remove the causes, 530 lines in all:

- Each order comes from a name, from the order of the emission, or from the order of the
  functions.
- With `--deterministic-object-ids=yes`, the id of a new mutable object comes from the content
  key of the object. An object with no key gets its id from the top-level statement that runs,
  and a count.
- The writer computes each memoized fact of a `UnionAll` before the save, and it writes no
  byte that the process did not set.

**The effect.** A whole build of the test executable and a build after an edit differ in 50 of
203,407,912 bytes of the image. Two stock builds differ in the same bytes: they hold the name
of a temporary folder of the build tool. After an edit of only a comment, one package file is
written in 0.84 s. Stock writes three files in 2.82 s. Upstream has the pull request #63150
for three of the changes.

## Part 4: a heap that no later collection writes (`gc-freeze`)

**The fault of stock.** A child of `fork` shares each page of its parent until one of the two
writes the page. This is the base of the tree of holders: a test starts as a fork of a process
that has the program. But the collector of Julia writes the mark bits into the header of each
live object. A full collection clears them and sets them again. The bytes are equal at the
end, but the kernel gave the child a copy of each page that the collector wrote. One full
collection in a child wrote 321 MB of the pages of its parent. A child also puts a new object
into a free cell of a page of its parent, which makes that page its own.

**The change.** `jl_gc_freeze` runs one full collection and then freezes each live object:

- Each live object gets the header bits of an old object that the mark never traces again. The
  write barrier remembers it at the first store into it. An object of an image has the same
  bits in stock.
- The pages and the large objects leave the lists of the sweep. No later collection frees or
  uses a cell of a frozen page.

The change has 142 lines in one file. CPython has the same function as `gc.freeze()`.

**The effect.** One full collection in a child writes 12 MB of the pages of its parent, where
it wrote 321 MB. The freeze of a heap of 404 MB takes 424 ms. A process that only loads and
forks calls it one time after each load.

## Part 5: a child of `fork` that is a process of its own (`fork-threads`)

**The fault of stock.** Stock Julia has no support for `fork`. A child of `fork` has one
thread and the state of its parent:

- **The event loop.** The child has the poll file, the wake file and the signal pipe of the
  parent. Two processes then read the events of one loop.
- **The signal thread.** The thread that listens for signals is not in the child. A SIGTERM
  does not end the child.
- **The memory of the JIT.** The JIT writes new code through a file that names the memory of
  the process. In the child, the file names the memory of the parent. A child that compiles
  writes into its parent.
- **The random state.** Two children give the same random numbers.
- **The threads.** `jl_start_threads` runs only at the start of a process. A test worker of
  today runs with two threads, and some tests need them.

A lock that another thread held at the `fork` stays locked in the child for ever. No change
can repair that. So the design has a rule in place of a repair: a process that forks has one
thread.

**The change.** Two entry points:

- `jl_reinit_forked_child` is the first call in the child. The child gets its own files for
  the event loop and a signal thread. It also gets its own file for the memory of the JIT, and
  new random states.
- `jl_start_more_threads(ndefault, ninteractive)` gives the child the threads of the option
  `--threads=ndefault,ninteractive`.

The change has 212 lines in 8 files, for Linux only. The parent must have one thread and no
thread of the collector. The child gets no thread of the collector.

**The effect.**

- The first call takes 0.1 ms. The start of 2 + 1 threads takes 0.2 ms.
- 1,000 of 1,000 children pass a workload of 16 tasks on 4 threads, one child at a time.
  1,000 of 1,000 pass with 8 children at a time.
- Without the first call, 10 of 40 children pass a test of the event loop with 8 children at a
  time.
- Each of 90 parts of the kernel test suite of projectured-julia passes in a child with 2 + 1
  threads: 5,607 checks pass. After 2,210 forks, the parent has one thread and works.

## Part 6: a code instance records what it took from a callee (`read-trace`)

**The fault of stock.** When a method gets a new body, Julia ends the code of each caller
through the back edges, level by level. It does not ask whether the caller depends on the new
body. Most callers do not. A caller reads one of three things from a callee:

1. **The summary:** the return type, the exception type, a constant result, the effects.
2. **A copy of the body:** the inline step copies the code of the callee into the caller.
   Constant propagation and semi-concrete interpretation also give the caller a result that is
   special to one call.
3. **A value:** concrete evaluation runs the callee at compile time and puts the result into
   the caller.

![The callers of a changed method, in stock and with the stop](diagrams/tour-stop.svg)

When the new body has an equal summary, only the callers of kind 2 and 3 need new code. But
stock stores no fact that tells the kinds apart. The stored edges of a code instance name each
callee, and they do not say what the caller took. A safe rule over the stored data must take
each caller whose edges name a changed method as a reader. For the large change of the study,
that rule gives about 9,700 of 49,676 method instances new code.

**The change.** The compiler writes an entry at each place where a caller takes more than the
summary: the inline step, the inline of a finalizer, a modify operation that the code
generator copies, constant propagation, semi-concrete interpretation, and concrete evaluation.
The entries of a code instance are its read trace, and the code instance stores the trace as
an analysis result. The stored edges stay as they are, so each stock reader of the edges works
as before. A second commit merges the traces when a code instance gets the machine code of a
second inference. A third commit is for an image that compiles a requested instance as another
instance. The image keeps the inferred code of the requested instance, so a kept caller finds
valid code after a load.

**The effect.** The package can make the exact list of the callers that read a changed body.
For the large change, 922 of 49,837 method instances get new code. The last test result comes
18.1 to 18.2 s after the edit, where it came after 35.4 to 35.5 s. The processor time after
the edit is 40 to 41 s, where it was 195 to 199 s.

## Part 7: a caller of the current world gets the current code (`current-code`)

**The fault of stock.** The stop keeps the machine code of a caller that reads only the
summary. Such a caller must then run the new body at its next call. Stock does not make sure
of that, because it never keeps such a caller. Two facts of stock cause the fault:

- A new definition with an equal signature makes a new method object. The kept caller names a
  method instance of the old method. A call through `jl_invoke` with that method instance runs
  the old body. A probe shows this.
- The code generator compiles the callee of a direct call also when the code of that callee is
  ended or its method is replaced. The new caller then has a direct call to the old body.

**The change.** One rule: a call of the current world never runs replaced code. When the call
names an instance of a replaced method, or ended code, it runs the code of the method in its
place.

- The insert of a method that replaces a method of an equal signature notes the pair.
- `jl_invoke` and the internal compile request take the instance of the method in place, for
  the same types.
- The JIT and the compile ahead of time link no direct call to a callee that is ended or
  replaced. The call goes through the trampoline to `jl_invoke`.
- A call of an older world keeps the old code. A task that runs in an old world sees no
  change.

**The effect.** A kept caller and a call through `jl_invoke` run the new body. A call through
the rule costs 13 to 143 ns, where a direct call costs 2 to 6 ns. Only a call to a replaced
method goes through the rule. In the tree of holders, the last test result of the large change
comes after 18.3 to 18.5 s. Without the rule it comes after 18.1 to 18.2 s.

## What no change does

- No change makes a process hold two versions of a program. One process has one method table
  and one world line, as in stock. The tree of holders gives each version its own process.
- No change makes the stock invalidation compare summaries. The stop is logic of the study,
  outside the runtime. It uses the trace of Part 6 and the rule of Part 7.
- No change supports `fork` in a process with more than one thread, or on a system other than
  Linux.
