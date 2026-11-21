# The design of compile apart from load (step B)

Status: a design for Step 9 of the plan `compiler-server-on-julia-master.md`
(in `contrib/reactive-compiler/plan/pending/` of the branch `merged-next` of
`levy/julia`). Nothing of it is built. The places refer to Julia master
`2aa7c9fd5b`.

## The goal

A process compiles a list of method instances to a relocatable object, with no
install of the result in its own caches. A store keeps the object with a table
of what it needs and what it read. Another process, later, installs the object:
its JIT links it, binds its slots to the objects of that process, and sets the
code of the code instances. No LLVM runs in that process.

## What master has

| part | where | what it does |
| --- | --- | --- |
| inference apart | `Compiler/src/typeinfer.jl:2380` | `typeinf_ext_toplevel` infers with an `InferenceParams` that names a `cache_owner`; `--trim` uses the owner `:trim`, so its results stay apart from the native cache |
| code generation apart | `src/aotcompile.cpp:1072` | `jl_emit_native` emits the code of a list of inferred code instances into an LLVM module; GPUCompiler.jl uses it |
| the tables of the emitted code | `src/aotcompile.cpp:179, 229, 261, 279` | `jl_get_function_id`, `jl_get_llvm_gvs` (the Julia object of each global slot), `jl_get_llvm_external_fns` (the callees in other images), `jl_get_llvm_module` |
| the JIT from outside | `src/llvm_api.cpp:37-96` | `JLJITGetJuliaOJIT`, `JLJITCreateJITDylib`, `JLJITAddObjectFile`, `JLJITAddLLVMIRModule`, `JLJITJDLookup`, `JLJITMangleAndIntern` |
| an object into the JIT | `src/jitlayers.cpp:2167` | `JuliaOJIT::addObjectFile` |
| code instances into the JIT | `src/gf.c:4517` | `jl_add_codeinsts_to_jit` compiles their sources with LLVM |
| the code of a code instance | `src/julia_internal.h:829` | `jl_read_codeinst_invoke` reads `invoke` and `specptr`; nothing sets them from outside |

## The gaps

1. **No entry point turns inferred code into an optimized object.** Only the
   writer of an image runs the optimization pipeline and emits objects, and it
   adds the data of the image and the tables of an image to them.
2. **Nothing records what the generated code read.** The external functions
   give the callees, but not their calling conventions, and nothing gives the
   type layouts, the code generation parameters or the target.
3. **Nothing sets the code of a code instance to linked code.** A tool can link
   an object into the JIT, but it can not make a code instance call it.

## The pull request, in three parts

1. **`jl_emit_object`.** It takes the inferred code of a list of code
   instances, emits it as `jl_emit_native` does in the form of an image (each
   reference to a Julia object goes through a slot), runs the optimization
   pipeline of the image writer, and answers one relocatable object with a
   table: the symbols of each code instance (`invoke`, `specptr`, the flags of
   its calling convention), the Julia object of each slot, and each callee.
   Size: a part of the image writer, without the data of the image.
2. **The reads of the generated code.** The table also holds, for each code
   instance, the callees with their calling conventions, the types whose layout
   the code uses, the code generation parameters and the target. A tool keys
   the object by the hash of these reads and of the inferred code.
3. **`jl_install_object`.** It takes the object and its table: it links the
   object into a `JITDylib` with `JuliaOJIT::addObjectFile`, defines each slot
   symbol as the address of the object of this process that the table names,
   looks up the symbols of each code instance, and sets its `invoke` and
   `specptr` with the release order that the JIT uses. No LLVM runs.

The test in Julia's tree: a process compiles a function apart and writes the
object and its table; a new process defines the same method, installs the
object, calls the function, and checks that no LLVM ran
(`Base.cumulative_compile_time_ns` stays the same).

## What CompilerServer.jl does with it

The server compiles the code instances that an edit made invalid with
`jl_emit_object`, and keeps each object in its store by the key of its reads. A
session that starts installs the objects of the store for the code instances
that it loads, and compiles nothing that the store holds. Until the pull request
exists, a prototype in the package can do parts 2 and 3 with `ccall` into the C
API of the JIT and of LLVM (LLVM.jl may not support the LLVM 23 of master), but
part 1 needs the change in Julia.

## Open questions

1. Must the object of a code instance hold its callees that the same batch
   compiled, or must each code instance be an object of its own? One object for
   each code instance gives the finest store and the most links.
2. A slot of a type that the new process does not have yet: the install must
   refuse the object, or define the type first. A refusal is the safe start.
3. The install must not race with the JIT of the same code instance: it must
   take the lock that `jl_add_codeinsts_to_jit` takes.
