# The changes of Julia that CompilerServer.jl needs

Status on 2026-11-25: the branch `pr-linked-products` of `levy/julia` at
`d7634dd080`, on the upstream master `2aa7c9fd5b`: 32 commits, 27 files, 1,991
lines added and 47 removed.

This list holds each change of that branch, by the reason why it exists. Keep it
current: a commit that adds, changes or removes a change of Julia changes this
list in the same step.

The groups:

1. **The minimum**: CompilerServer.jl does not work without it, or gives a wrong
   result, or gives a build or a product that is much slower or larger.
2. **Equal bytes**: a rebuild writes the bytes of a whole build. CompilerServer.jl
   works without it.
3. **Not needed now**.
4. **Not written yet**: changes that are planned or proposed, with their group.
5. **Tools**: aids for the work on the other groups; not for upstream.

The lines of a change are the added lines of its commits. A later commit replaces
some lines of an earlier one, so the sum (2,158) is above the net count. All
changes were built and run only on Linux x86-64.

## 1. The minimum

| # | change | where | lines | commits | what happens without it | test in the Julia tree |
|---|---|---|---|---|---|---|
| 1 | Compile a list of inferred code instances into one relocatable object, with the names of a store: a call to a function of another object stays a symbol (`jl_emit_object`) | `src/aotcompile.cpp` | 182 | `e77ae1533c`, `ca20d6a9c0` | No part can be made. | `compile_apart` |
| 2 | Many objects in one call, with the LLVM work on many threads, and one map of the names of the code instances for the call (`jl_emit_objects`) | `src/aotcompile.cpp` | 149 | `1c16fbf215`, `ff99565fbb` | It works, but slowly: the emission of the parts of one system image took 593.2 s for 38,788 parts one at a time, and 143.5 s for 30,809 parts on 12 threads. Without the one map (`ff99565fbb`) the emission is quadratic: each part made a map of the names of all code instances of the build, and the first build of the executable of the test project took 258 s; with it 172.5 s, and about 150 s with groups of 32 parts for each thread. | none |
| 3 | Install objects in a running process with no LLVM: link them in one JITDylib, fill their slots, give the code instances their code (`jl_install_objects`) | `src/jitlayers.cpp` | 120 | `eeb2968d30`, `5e30f7d3ea`, `a6a7b7737e` | No reuse in a running process (the reactive cycle). The builds of package files and of executables do not use it. | `compile_apart` |
| 4 | The writer of a package file or of a system image takes the machine code of a function from a part and does not compile it: the call of the provider, the split of the list of code, the aliases, a shard of the image tables for the parts, the objects as members of the archive (`jl_set_code_parts`); the table of the image takes a code instance of a part once | `src/aotcompile.cpp`, `src/jitlayers.h` | 343 | `b786281c96`, `c092fb0570`, `dd7c4b9ec4` | No reuse in a package file or in an image. Without the last commit a stack trace in an executable with parts has no inlined frames and no method instances: the list of code of the writer of an image names a code instance more than once, each item got two indexes of the table of function pointers, and the lookup of a frame takes the first index, which had no code instance (23,197 of 24,577 function pointers of the executable of the test project; stock: 0 of 12,631). With it the stack trace equals that of stock, and the image is 2.27 MB smaller. | none (the harness of CompilerServer.jl compares the stack trace with stock) |
| 5 | An entry of the table names a code instance, and an object can be the path of its file | `src/aotcompile.cpp` | 57 | `3975fe4802` | Wrong: two code instances of one method instance took the functions of one part (12 names of one system image did not link). Large: each object was in the memory of the writer. | none |
| 6 | The writer loads the provider by name only when it calls it, and the call leaves no root with the tag of the package and no new code of the package (`jl_parts_provider_enter`, `jl_parts_provider_leave`); an error for an object of a module that the file does not require | `src/aotcompile.cpp`, `src/staticdata.c` | 68 | `e2c61fc4af` (without the freeze of the ids) | Wrong: each package file with parts required CompilerServer.jl and its dependencies, and the loader rejected such a file when another file of a dependency was loaded. | none |
| 7 | The writer roots the table of the parts itself until the image is saved (`jl_get_llvm_code_parts`) | `src/aotcompile.cpp`, `src/staticdata.c` | 27 | `0e707a7430` | Large: the system image held the table (the image 244.9 MB, and 230.7 MB with the change). | none |
| 8 | The functions and the slots of a part are hidden symbols; the install looks them up among all symbols of its JITDylib | `src/aotcompile.cpp`, `src/jitlayers.cpp` | 10 | `67820a0472` | Large and slow: the image exported 136,581 symbols of parts (stock: 8). | `compile_apart` (the install) |
| 9 | One copy of the helpers of 16-bit floats for each image (`linkonce_odr`, hidden, in a COMDAT group) | `src/aotcompile.cpp` | 6 | `67820a0472` | Large: each of 25,046 objects had its own 7 helpers, each with an unwind entry. With 8 and 9 the image went from 230.7 MB to 211.0 MB, and the three package `.so` files from 1,989,008 to 1,014,816 bytes (stock 915,304). It also changes stock images. | none |
| 10 | The debug information of code for an image names a source file of a package relative to the package (`jl_set_image_source_paths`), and a stack trace maps the name back (`Base.fixup_package_path`) | `src/codegen.cpp`, `base/loading.jl`, `base/stacktraces.jl` | 62 | `dde6b68e60` | Wrong: 841 of 1,627 parts named the folder of the worktree that compiled them, so stack frames in another worktree named its files. | none |
| 11 | The tests of 1 and 3 | `test/compile_apart.jl`, `test/choosetests.jl` | 108 | `14687ab4f5`, `7b54c22304` | | |
| 25 | A package file carries the methods that its process added to a module of an image: the process names them (`jl_set_session_methods`), and the writer puts them in the list of the methods that the load makes active | `src/staticdata_utils.c` | 24 (and 81 of its test) | `27c6d4974d` | No file of changes (the binary keeps the image of its first build and loads a small package file for each edit): the load does not make a new method of a module of an image active, and the program gives the old result. | `test/compile_apart.jl`: a process adds a method to `Base.sum` and writes it; a new process restores the file, with the list and without it |
| 26 | A record of what running code uses by a decision of the runtime, while a process sets a holder (`jl_set_use_record`): the method instance that the lookup of a call finds (a dynamic call, a macro call, `invoke`, a compiled top-level thunk), the instance whose code runs for a method instance with no compiled code, the binding that the interpreter reads or that `getglobal` and `isdefined` find by name, the module whose names a call lists, and the tuple type of a query of the methods of a function. The fast path of a dynamic call has no new instruction: the set of a holder empties the call-site cache, and the test is on the slow path of the lookup | `src/gf.c`, `src/interpreter.c`, `src/builtins.c`, `src/module.c`, `src/julia_internal.h` | 93 (and 120 of its test) | `d7634dd080` | It works, but slowly: the trial of an edit evaluates each top-level form that the names of the sources can not leave out. On projectured that is 2,468 of 2,565 forms and 11.0 of the 17.9 s of a small edit; with the record, the trial of an edit of a function that no form uses evaluates 1 form in 0.5 s. Stock Julia has no such record: its dispatch trace marks a method instance one time for the process, and only when the lookup misses each cache. | `use_record` |

Sum: 1,345 lines.

## 2. Equal bytes

| # | change | where | lines | commits | upstream |
|---|---|---|---|---|---|
| 12 | The work list of a build is sorted by file, line and name | `Compiler/src/precompile.jl` | 24 | `9376816a09` | pull request #63150 (open) |
| 13 | The GC frame gets its slots in the order of the allocas | `src/llvm-late-gc-lowering.cpp` | 19 | `8f619ca202` | pull request #63150 (open) |
| 14 | The global slots are numbered by name | `src/aotcompile.cpp` | 14 | `f8cec77e7c` | pull request #63150 (open) |
| 15 | The tables of an image take the order of emission, not of addresses | `src/aotcompile.cpp` | 42 | `f0a7bfd4b1` | not sent |
| 16 | The list of the emitted code instances takes the order of their functions | `src/aotcompile.cpp` | 28 | `a6430b45de` | not sent |
| 17 | Fixed object ids, with `--deterministic-object-ids=yes`: the id of a new mutable object comes from the key of the object by its kind, else from the top-level statement that runs, and a count; the GC removes the id of a dead object | `src/builtins.c`, `src/toplevel.c`, `src/gc-stock.c`, `src/jloptions.c`, `base/options.jl`, `base/util.jl` | 204 | `b0b587bf20`, `07400635b9` | not sent |
| 18 | With that option, a process writes no byte that it did not set: a new object starts with zero bytes, and the writer writes zeros in the bytes that no field holds | `src/gc-stock.c`, `src/staticdata.c` | 89 | `08c3a570ea` | not sent |
| 19 | While the provider runs, an object gets no fixed id (`jl_freeze_object_ids`) | `src/builtins.c`, `src/staticdata.c` | 17 | `e2c61fc4af` (the freeze) | not sent |
| 20 | The writer computes each memoized fact of a `UnionAll` before it saves it | `src/subtype.c`, `src/staticdata.c` | 17 | `6f0e495eaf` | not sent |
| 22 | With deterministic object ids, the instance of a type that the GC keeps for ever (the empty memory of a memory type, the instance of a mutable type with no field) has a key of its kind, from its type, and an object with a key of its kind gets its id also while the ids are frozen; a module that a writer of a system image makes gets its build id from its name and its parent, not from the clock (`jl_deterministic_key_id`) | `src/builtins.c`, `src/module.c` | 38 | `459678ed26` | not sent |
| 24 | A definition that a part keeps for itself (an adapter of a `@cfunction`, a constant) gets the name `jl_local#<index>`, by its place in the module of the part | `src/aotcompile.cpp`, `test/compile_apart.jl` | 35 | `d697d45a14` | not sent. Stock codegen names the adapters of a `@cfunction` with a counter of the process (`j_13_gfthunk`), so the object of a part with a C callback depended on which parts the process emitted before it: one part, emitted two times in one process, gave two objects that differed in 1 byte. A build that listed such functions in another order than the build that made their parts differed from a whole build: the image of the executable of a second worktree of the test project in 112 bytes (50 as between two stock builds, and 62 in the names of 30 adapters). With the change the image of that executable is 44,016 bytes smaller (201,686,216 against 201,730,232), and a build of the package files with each part in the store takes the same time (3.48 s against 3.53 s, the median of 8 builds each, in turn). The harness on `d697d45a14` passes all 369 checks: its second worktree listed the four functions with a C callback at another place again (text symbols 3,950 to 3,997 of the image against 13,977 to 23,025 in the first worktree), and its image differs from a whole build in 49 bytes. It has a test in `compile_apart`. |

Sum: 527 lines. Only change 24 has a test in the Julia tree.

What equal bytes give:

- The guard: a byte comparison of a rebuild with a whole build of the same
  sources shows each fault of the reuse (25 steps of the harness).
- The image of an executable: a whole build and a rebuild differ in 50 bytes of
  203,407,912 (test project, small), as two rebuilds do and as two stock builds
  do: the name of the temporary folder of PackageCompiler and what follows from
  it. No change of Julia is only for the executable: CompilerServer.jl writes the
  image in a process that only takes parts (`apart_image_passes`), so the run of
  the provider leaves the same objects in each build. Change 24 belongs to
  it: without it, a build that lists a function with a C callback at another
  place than the build that made its part differs from a whole build in the
  names of the adapters of the callback.
- One gain of build time rests on it. CompilerServer.jl gives a package file a
  build id from its content. A rebuild with the same content then has the same
  id, and the packages above it stay valid. After an edit of only a comment,
  parts build 1 package in 0.84 s, and stock builds 3 packages in 2.82 s (test
  project, small, 8 cores). An id from the inputs of a build, which needs no
  equal bytes, can give the same gain; it is not built.

## 3. Not needed now

| # | change | where | lines | commits | why |
|---|---|---|---|---|---|
| 21 | A reader of images by object: the image and the word offset of an object, and the object at an offset (`jl_object_image_offset`, `jl_image_object_at`) | `src/staticdata.c` | 32 | `b5ddc38ad0` | Only the link cascade of `src/link.jl` calls them, and only a gate test runs it. The products with equal bytes now come from the writer, not from a link. |

## 4. Not written yet

| change | group | state |
|---|---|---|
| The check of loaded code trusts a partition of a name that the same image brought (a rule in `Compiler/src/reinfer.jl` and `bindinginvalidations.jl`), a package file carries the new partitions of the names of other modules, and the load does the installs of a file in the world in which its methods get active | the file of changes | Not written. Today the loader of CompilerServer.jl (`changes_install!`, `changes_load`) installs each name with `jl_replace_binding`, and then writes the first world of the partition, the mark `did_scan_source` of the methods of the module, and the first world of the code of the file. That is correct for the program, and not for a package file that the program loads later. |
| The debug information of a part in a form that costs less: no name tables, and a table of the address ranges of the units | a smaller image, and less memory at the first stack trace | Not tried. An image with parts has a compile unit for each part (4.5 MB more debug sections in the executable of the test project). The first stack trace of a process reads them: 49.4 ms and 69 MiB against 35.9 ms and 34 MiB of stock. |
| An image saves a method instance only when it has code for it or something refers to it: the pruning of `--trim` (`jl_prune_method_specializations`) for each system image with a selection of code | a smaller image (not needed for equal bytes: see below the table) | A probe of 2026-11-22, not finished (`docs/probes/weak-specializations.patch`, 39 changed lines). With it an executable builds and runs, 2,623 method instances with no code go that stock also has, and the image goes from 203.6 MB to 201.9 MB. It is not correct yet: see the two rows below. |
| The same rule for the dispatch cache: an entry is saved only when the image has code for its method instance | a smaller image | With the probe above, the entries of the dispatch cache keep 2,121 method instances with no code. With the whole dispatch cache dropped (a measurement only), the image is 195.1 MB. Not written: the dispatch cache has its own structure in `src/gf.c`. |
| The pruning of `--trim` is not correct for an image that compiles more code when it runs | a smaller image | Found by the probe: a build of Julia itself with it fails. A method that keeps no specialization got a copy of the shared empty vector, which the runtime does not know by identity (fixed in the probe). The second stage still crashes in `jl_specializations_get_linfo_`: an index of a method's list names a slot that is not valid. The next step is a debug build of Julia, with its assertions. |
| An image saves no method that is newer than the selection of its code (the methods of the provider) | a smaller image: the image of an executable keeps the methods of the provider | proposed 2026-11-22 |
| One form of the hook of change 4, in the Julia driver of an image build (`compile_and_emit_native`): no static pointer that the GC does not see, no `Base.require` from C++, and the provider answers the list to compile with the table; this removes the match by method instance (about 75 lines of C++) | the minimum, in a form that upstream can accept | proposed by the review of 2026-11-22 |
| Remove the single `jl_emit_object`: CompilerServer.jl calls only `jl_emit_objects` | the minimum | proposed by the review |
| `Base.fixup_package_path` tests the first byte before it makes a string | the minimum | proposed by the review |
| The sort key of the work list also separates two method instances of one method | equal bytes | proposed by the review |
| Tests in the Julia tree: a package file with its code from parts; a frame whose name maps back; two builds of a small package with the same bytes | all groups | missing |
| The documentation of the option, and NEWS | equal bytes | missing |
| A build and a run on macOS and on Windows (hidden symbols, COMDAT groups, the install) | all groups | not done |

The first four rows were planned for equal bytes of the executable. They are
not needed for that since 2026-11-22: the owner chose that the image is always
written by a process that only takes parts, and that needs no change of Julia.
They stay as possible gains of size.

## 5. Tools

| # | change | where | lines | commits | use |
|---|---|---|---|---|---|
| 23 | A log of the objects of an image, with `--trace-image-objects=<file>`: a line for each object that the writer saves, with its index, its place, its type, the index of its referrer (the object whose walk queued it first) and a name with no address | `src/staticdata.c`, `src/jloptions.c`, `src/jloptions.h`, `base/options.jl` | 149 | `137800835e` | `bench/image_log.jl` compares two logs: the objects that only one image saves, with the chain of the referrers, and the object of each byte that differs. The log of the executable of the test project has 1.63 million lines. |

What the log found on its first day (2026-11-22), between a whole build and a
rebuild of the executable of the test project, and between two rebuilds:

- A rebuild put copies into the slots of the parts (1,722 expressions, 714
  unions, 323 `UnionAll` types, 39 regular expressions). Fixed in
  CompilerServer.jl: a new part resolves its slots from its record too.
- Two rebuilds differed in 131 bytes: 6 stored ids of empty memories and 3 build
  ids of modules (change 22), the temporary name of the prelude (fixed in
  CompilerServer.jl), and the temporary path of the build script of
  PackageCompiler with the hashes that follow from it. Now two rebuilds differ
  in 50 bytes, all of the last kind, as two stock builds do.
- A whole build differed from a rebuild by what the run of the provider makes:
  the objects of the next table. The run of a provider that makes parts calls
  other code than the run of a provider that only takes parts, and the image
  saves the method instances and the entries of the dispatch cache of both.

The difference between the image of a process that made each part and the image
of a process that took each part (objects that only one image saves, of 1.63
million):

| what | only when each part is made | only when each part is taken | what holds them |
|---|---|---|---|
| method instances, with their tuple types | 1,151 | 110 | the specializations of a method, and the dispatch cache |
| entries of the dispatch cache | 1,067 | 50 | the dispatch cache |
| code instances | 0 | 32 | the roots of the methods of the provider |
| other (vectors, memories, debug information) | about 2,500 | about 300 | below the objects above |

No change of Julia removes this difference now. CompilerServer.jl writes the
image of an executable in a process that only takes parts: when the process of a
build made new parts, the build runs once more. The image of a whole build (2
passes) and the image of a rebuild (1 pass) then differ in the 50 bytes of two
rebuilds. For a build of the code of the store to make no part, the writer
compiles 17 of the 32,198 functions of the executable itself: their part can
serve no build (a literal object with no key, a type of a module with no path, a
method that Base deleted).

## Open points for upstream

- Change 4 keeps the provider in a static pointer that the GC does not see, takes
  three forms (a table, a function, a package by name), and calls `Base.require`
  from the code generator.
- Changes 17 and 18 are the hardest to argue: one option reaches `builtins.c`,
  `toplevel.c` and the GC, and the zero bytes cost one test of the option on the
  path of each allocation, only in the stock GC.
- Change 9 changes stock images on each platform.
- Change 10 needs a word of upstream on the form of the name
  (`@<name>/<uuid>/<path in the package>`).
- The suites of Julia that the changes can reach pass on the branch
  (`compile_apart`, `stacktraces`, `cmdlineargs`, `precompile`, `gc`, `subtype`,
  `loading`, `errorshow`: 489,206 checks pass; the one failure is the `rr`
  recorder, which does not know the CPU of the test machine).
