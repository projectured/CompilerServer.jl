# Compile apart from load (step B)

> **Kind:** design · **For:** developer · **Status:** current · **Stands on:** [architecture.md](architecture.md), [julia-changes.md](julia-changes.md)

Status: built on the branch `pr-compile-apart` of `levy/julia` (off Julia master
`2aa7c9fd5b`) and in `src/apart.jl`. The plan is Step 9 of
`compiler-server-on-julia-master.md` (in `contrib/reactive-compiler/plan/pending/`
of the branch `merged-next`).

## The goal

A process compiles a list of method instances to relocatable objects, with no
install of the result in its own caches. A store keeps the objects with a record
of what each one needs and what it read. Another process, later, installs the
objects: its JIT links them, binds their slots to the objects of that process,
and sets the code of the code instances. No inference and no LLVM run in that
process.

## The parts

Each function of the store is a part: an object of its own. A call of a part to
another function of the store is a symbol, which the link resolves, as a direct
call between the parts of a stock image is. A function of the system image gets
no part, only a record: a call to it links to the code that each process has,
because the settings of the store fix the system image.

## What Julia gives

1. **`jl_emit_object(codeinfos, parts)`** (`src/aotcompile.cpp`). It emits the
   inferred code of a list of code instances as `jl_emit_native` does, in the
   form of an image (each reference to a Julia object goes through a slot),
   runs the optimization pipeline of the image writer, and answers one
   relocatable object. `parts` is a table of names: a function of a code
   instance of the table gets its name, and a call to one that the object does
   not compile stays a declaration of that name. The answer gives the Julia
   object of each slot, the symbols of each code instance, and the calls to
   other parts with their calling conventions.
2. **`jl_install_objects(objects, functions, externals)`** (`src/jitlayers.cpp`).
   It links the objects into one `JITDylib`, defines each name of `externals` as
   code that the process has, fills the slots of each object, and sets the
   `invoke` and `specptr` of each code instance with `jl_publish_compiled_ci`.
   No LLVM runs.

The test in Julia's tree (`test/compile_apart.jl`) compiles two functions as two
parts with a call between them, installs them in a new process, calls them, and
checks that no compile ran.

## What the package records

`compile_apart` writes, for each part, the object, a key for the Julia object of
each slot, the calls to other parts, and the record of its function: the types
of its method instance, a key of its method, the results of its inference, the
keys of its edges, the globals that the sources of its method and of the
methods of its edges read, the records of the functions that it calls, and the
definitions of the types that its keys and its record name. So each record is
checked alone. The manifest of the compile holds the settings of the build.

- A key of a method holds its signature, its place, and a hash of its
  uncompressed source: the compressed source holds the build id of its cache
  file.
- A key of a type resolves by name, so the definition of each type must be the
  same in the process of the install.
- The compile reads its store back, and takes out what does not read back the
  same: on master, `Serialization` breaks a type with the type variable of a
  struct.

## What the install checks

`install_apart` makes the code instance of each part from its record, with no
inference, and checks the edges with the check of the loader
(`scan_new_code!`). A part links when its record holds in this process, its code
instance is valid, its slots resolve, and each function that it calls is a part
that links or code of the process with the same calling convention. Code of
another build, CPU or settings installs nowhere.

## The store

Many builds share one store: the builds of each worktree, of each package and
of each system image.

    <store>/pool/<name>/<version>.o        the object of a part
    <store>/pool/<name>/<version>.record   its record
    <store>/products/<product>             the manifest of one product

- The name of a part is the interface of its function, which a build knows
  before it compiles: the settings, the method place with its file relative to
  the root of its package, its types and its return type. So each worktree of
  the same code names a part the same, and a caller that calls the function by
  its name links to a new body of it.
- The code of a function depends on its body, on what it inlines and on the
  definitions that it reads. So one name can have more than one version, and
  the version is a hash of the record. A writer takes the first version of a
  name whose record holds, the newest first.
- A record holds the identity of its code: its name, the hash of its source,
  and for each edge the interface of a callee that the code calls by its name
  and does not inline (the name, the effects, the exception type), else the
  identity of the callee in depth. The inlined callees are the frames of the
  debug information of the code instance. So an edit of a function makes new
  parts for the functions that inline it, directly or through other inlined
  functions, and the functions that only call it keep their parts.
- A file is written whole, by a rename, and a version never changes.
- The manifest of a product names the parts that its last build took, and the
  root of the product: the folder of the package, or the file of the image.
- `apart_clean_store(store; grace)` removes each manifest whose root is gone,
  and each version that no manifest names and that no build took for the grace
  time (7 days).

## Open questions

1. The install does not take the lock that `jl_add_codeinsts_to_jit` takes. The
   compare-and-swap of `jl_publish_compiled_ci` keeps the code of a JIT compile
   that came first.
2. Not covered yet: overlay method tables and opaque closures.
3. The debug information of a part names the files of the worktree that
   compiled it first, so a backtrace in another worktree names those files.
4. `install_apart` does not check the identity of the code yet: an install
   can take a part whose inlined callee of a callee changed.
