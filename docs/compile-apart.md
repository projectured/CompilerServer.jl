# Compile apart from load (step B)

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
keys of its edges, and the globals that the sources of its method and of the
methods of its edges read. The store also holds the settings of the build and
the definitions of the types that the keys and the records name.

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

## Open questions

1. The install does not take the lock that `jl_add_codeinsts_to_jit` takes. The
   compare-and-swap of `jl_publish_compiled_ci` keeps the code of a JIT compile
   that came first.
2. The parts compile one after the other. They are independent, so a whole
   build can compile them on all threads.
3. Not covered yet: overlay method tables and opaque closures.
