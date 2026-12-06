# Products written by a link (step D)

> **Kind:** design · **For:** developer · **Status:** current; the first prototype is built · **Stands on:** [architecture.md](architecture.md), [compile-apart.md](compile-apart.md)

Status: a design for Step 11 of the plan `compiler-server-on-julia-master.md`
(in `contrib/reactive-compiler/plan/pending/` of the branch `merged-next` of
`levy/julia`). The first prototype is built: `src/link.jl` and the gate
`test/gates/link_cascade.jl`. The places refer to Julia master `2aa7c9fd5b`;
`sd.c` is `src/staticdata.c`, `sdu.c` is `src/staticdata_utils.c`.

## The goal

A package file (and later a system image) is written by a link of stored
parts, with no run of the package and no inference of unchanged code. The
loader of Julia does not change: a linked file is an ordinary file.

Two needs follow from the measurements of steps B and C:

1. **The cascade.** When a package A changes, the files of the packages above
   A are written again today by a precompile of each package. On the kernel, a
   precompile spends 3.4 s of 6 s in the load of the source and in inference,
   and the parts of step C remove only the LLVM work. A link writes the file of
   a package B above A again with no run of B.
2. **The proof.** A whole build also goes through the link. So a link after an
   edit must give the same bytes as our own whole build of the same sources.

## What a package file is

A package file is a pair (`sd.c`, `sdu.c`, `base/loading.jl`):

- The `.ji` file holds a header, the heap of the package, the source text and
  two checksums. The header holds the flags of the cache, the root modules with
  their build ids, the source files (path, size, hash, mtime), the preferences,
  and the required modules with their build ids (`write_mod_list`, `sdu.c:540`).
- The heap has sections in this order (`sd.c:3558-3652`): the objects, the
  constant data, the symbols by name, the lists of relocations, the records of
  the slots and of the functions, the special roots, and the lists of the
  links to other images.
- The writer can compress the heap with zstd (`sd.c:3832`). The default is no
  compression. The reader of the prototype reads only a heap with no
  compression.
- The `.so` file holds the native code, the checksum of the heap
  (`jl_system_image_checksum`) and the tables of the shards.

A reference to an object of another image is a pair: the index of that image
in the list of required modules, and the word offset of the object in the heap
of that image (`add_external_linkage`, `sd.c:1314`). The loader checks the
name, the uuid and the build id of each required module, position by position
(`read_verify_mod_list`, `sdu.c:918`).

The build id of a module has two halves. The high half is the checksum of the
heap. The low half is random, set when the module is made
(`m->build_id.lo = bitmix(jl_hrtime() + count, jl_rand())`, `module.c:609`); it
is also the key of the roots of the methods in the compressed sources.

The lists of a package are: the modules of the package and their order of
`__init__`; the methods that the package adds to functions of other images, with
their records (`extext_methods`); the new roots of methods of other images
(`method_roots_list`); the types, method instances and bindings that the loader
must make unique against the process; and the objects that it must fix up.
Edges live in the code instances. The writer replaces all worlds, all `invoke`
and `specptr` pointers and all timings with fixed values (`sd.c:1995-2040`), and
the loader sets them. So no byte of a file depends on worlds.

## What makes two builds differ

Two stock writes of WriteApp from the same sources differ in 2,110 of 47,258
bytes of the `.ji` file and in 43 of 20,008 bytes of the `.so` file. The
prototype found these causes, word by word:

- **The build id.** Its random low half appears 68 times in the `.ji` file of
  WriteApp: in the header, in the dump of the module, and as the key of the
  roots in the compressed source of each method.
- **The object ids.** The writer puts `jl_object_id(v)` in the word before the
  tag of each mutable object that is not a type, a type name, a string, a simple
  vector or a module (`sd.c:1659-1671`). For a new object, this id is a hash of
  its address in the writer process. The loader keeps the word, and
  `jl_object_id` of an object of an image reads it (`builtins.c:572-574`). So
  `objectid`, and each `IdDict` and `Dict` of the heap that a mutable object
  keys, stay valid after the load. LinkB has 260 such words.
- **Three tables in the order of addresses** (`aotcompile.cpp`): the function
  table and its record (`ci_funcs`), the slot table and its record
  (`global_targets`), and the link of the calls (`call_targets`), which makes
  the thunks of external calls and their slots. Commit `f0a7bfd4b1` of the
  branch `pr-linked-products` gives each of them the order of the module, which
  is the order of emission.
- **What follows from them:** the checksum of the heap in the header and in the
  `.so` file, the two checksums at the end of the `.ji` file, and the GNU build
  id note of the `.so` file. `lld --build-id` makes the note as the BLAKE3 hash
  (20 bytes) of the BLAKE3 hashes of each MiB of the file, with the note set to
  zeros.
- Other sources that a larger package can show: the counters of generated
  names (`gs_ctr`, `symbol.c:134`; `Module.counter`, which names closures), and
  the mtimes and the preferences in the header.

## The parts

1. **A code part** (step C, built): the machine code of one function, with a
   record of what it reads.
2. **A definition part**: the objects that one top-level expression makes:
   methods, types, bindings, the types of closures, the values of constants,
   docstrings. It holds a key in place of each reference to an object outside
   the part. Its key is the print of the expression and the keys of what the
   expression reads.
3. **An effect on another module**: a method added to a function of another
   image, a new specialization or a new root of a method of another image, a
   backedge into another image. Each belongs to the part that made it: a method
   to its definition part, a specialization or a root to its code part. A
   change at the top level of the state of an object of another image is in no
   stock file either; it lives in `__init__`, and a part holds none.

## The link

A link puts parts into a heap: it gives each object an offset, writes each
reference inside the file as an offset and each reference to another image as
an index and an offset, writes the lists, the header and the checksums, and
patches the checksum in the `.so` file. Its choices must come from content:
the order of the objects from the keys of the parts, the low half of the build
id from the keys of the parts of the module, and the generated names from the
place and the text of their expressions.

## The first prototype: the cascade by a link of references

The cascade needs no definition parts at first. The heap of B names objects of
A only by their offsets in the heap of A. After a change of A, a link of B:

1. reads the heap of B as objects and references;
2. maps each reference into the old A to the key of its object, by a table of
   keys that the write of the old A left beside its file;
3. maps the key to the offset in the new A, by the table of the new A;
4. writes the heap of B with the new offsets, the new build id of A in the
   list of required modules, and new checksums.

B links in this way when none of its own parts depends on the change: no code
of B inlined a changed function of A, and no type of B holds a changed type of
A. Else those parts of B compile again, as in step C.

The proof of the prototype: two packages A and B; edit A; link the new file of
B; compare it byte for byte with our own whole build of B on the new A. Our
own whole build is the stock writer, followed by our writer with the choices
from content (the build id at least), so that both go through the same writer.

This needs part 1 of the pull request: a reader and a writer of the heap at
the level of objects, pointers and tables. `sd.c:5001` asks for it: "TODO?:
refactor to make it easier to create the package inspector". The loader
already gives a part of it: with `completeinfo`, it gives the restored modules,
the order of `__init__`, the internal methods, the methods that the file adds to
other images, the new roots of methods of other images, and the sizes of seven
sections (`sd.c:5092-5096`).

## The results of the first prototype

The gate makes three edits of LinkA: no change, a new function at the end, and
another body of a function that LinkB does not call. For each edit:

- The link maps the 16 objects of LinkA that LinkB names. Each has a key, and
  each key finds its object in the new LinkA. The new function moves 4 of them,
  and the link changes 6 references.
- The linked LinkB loads from the linked file and gives the same output.
- The link takes about 0.65 s. A stock write of LinkB takes about 0.76 s. Both
  include the start of a Julia process.
- With one build id in both files, the linked file and a stock write of LinkB
  on the new LinkA differ in 2,083 to 2,085 bytes of 64,515 of the `.ji` file,
  and in 24 bytes of 18,560 of the `.so` file. These are the 260 object ids
  and the checksums and the note that follow from them. With the object ids of
  the stock write, both files are equal in each byte.

Facts that the link needs and that the design did not name:

- The heap of B holds the low half of the build id of A as the key of the roots
  of the methods of A, in the compressed source of each code instance of B of a
  method of A. The link replaces each such key.
- A key of a value (an immutable object, such as the debug info of an inlined
  callee) finds its object by `===` among the objects of the new A.
- An object of an image that the loader made unique (a type) keeps the unique
  object in its first word; a reader of a loaded image must not call a function
  on it.

## Open questions

1. The first prototype: the cascade by a link of references, before the
   definition parts. Proposed: yes, because the cascade is the largest cost
   (99 package files for one edit), and it needs no definition parts.
2. The reader and the writer: in C in `sd.c` (part 1 of the pull request), or
   in Julia in CompilerServer.jl from the sections of the file. Proposed: a
   Julia reader first, for the prototype, and the C interface for the pull
   request when the prototype shows what it must give.
3. The key of an object of A that B names: the key of step B (method by place
   and source, type by name and definition, binding by module and name). What
   B can name is open: types, functions, bindings, methods, method instances,
   code instances, modules, constants. A `Core.BindingPartition` of A has no
   key yet: a LinkB with an `IdDict` constant keyed by a `Ref` constant of LinkA
   names one, and the link stops with an error and writes no file.
4. The object ids. Two writes of the same sources give other ids, so no link
   can give the bytes of a whole build in them, unless the ids come from
   content. A hash table of B whose key is a mutable object of A goes wrong
   after a link of B, because the new A gives that object another id; a stock
   cascade compiles B again.
