# Probe: a file of changes beside the image of the first build

> **Kind:** study · **For:** developer · **Status:** current · **Stands on:** [architecture.md](../../../design/architecture.md)

The mechanism that came from this probe is `src/changes.jl`, with the gate
`test/gates/changes.jl`. The Julia change of the probe is on the Julia branch
as `27c6d4974d`. The scripts here stay as the small form of the idea: they
evaluate the changed expression directly, with no apply of the server.

The question of the probe (2026-11-23, plan `test-project-builds.md`, parts C1
and C2): can the binary keep the image of its first build, and load a small
file with the changed code when it starts? Then an edit writes some hundred
kilobytes, not one image of 200 MB.

The answer: yes, with the package file format of stock Julia and one change of
Julia of 25 lines.

## How it works

1. A normal Julia process has the program from images: the image of the
   executable, or the system image and package files.
2. Before the first edit it makes the module `Changes`, while the options of a
   package build are set. So each new root of a method gets the key of that
   module.
3. It evaluates the changed top-level expressions. Julia makes the code that
   depends on them invalid.
4. It compiles again each specialization whose machine code of an image is
   invalid now, or whose method the edit replaced, by its signature.
5. It gives Julia three lists: the new code instances (the stock list of new
   code), the new methods (`jl_set_session_methods`, the change of Julia), and
   the new or changed names of the modules of the program with their values
   (data of the module `Changes`).
6. It sets the options of a package build and exits. Julia writes the package
   file of `Changes` at the exit. The link makes `Changes.so`.
7. The program with the first image restores that file with the stock loader.
   It installs each name with the stock `jl_replace_binding`. Then the stock
   check accepts the code of the file.

## The files

| file | what it is |
|---|---|
| `session-methods.patch` | the probe patch of Julia: `jl_set_session_methods`. It is on the Julia branch now (`27c6d4974d`). |
| `P/`, `write.jl`, `load.jl`, `link.jl`, `kinds.sh` | the small probe: five kinds of edit of a package of five functions |
| `scale.jl`, `scale_write.jl`, `scale_load.jl` | the probe with the generated test project of `bench/` |

Run them with the Julia of the branch:

    documentation/study/probes/changes/kinds.sh <julia> <work dir>
    <julia> --project=. documentation/study/probes/changes/scale.jl <work dir> "<edit of bench/edits.jl>" [reuse]

## Results

The small probe: an edit of a body, a closure, a new function, a constant, and
a struct that is defined again. In each case each code instance of the file is
valid at the load, the result is that of the edit, and no function of the
package compiles again.

The test project (small, 8 cores, load average 4). The normal build of the
executable takes 169.7 s, and its image has 201.4 MB.

| edit | compiled again | the whole process, from its start to its exit | the file (`Changes.so`) |
|---|---|---|---|
| the body of a leaf function | 53 specializations, 0.29 s | 1.46 s | 128 KB |
| the body of a function that callers inline | 14, 0.06 s | 0.92 s | 102 KB |
| the bottom of a chain of inlined functions | 11, 0.17 s | 1.12 s | 113 KB |
| a new function | 0 | 0.81 s | 73 KB, 2 names |
| a new method of a function of the package below | 0 | 0.81 s | 73 KB |
| the value of a constant | 9, 0.06 s | 1.04 s | 98 KB, 1 name |

- In that time: the start of the process from the image 0.27 s, the evaluation
  of the changed expression 0.4 to 9 ms, the write at the exit about 0.5 s.
- The link of the file takes 0.012 s.
- The load in the program: restore 0.6 to 1.5 ms, check 0.5 to 0.9 ms.
- The program with the first image and the file gives the output of a session
  from the edited sources, and it compiles no function of the project.

## What the probe found

- Without `jl_set_session_methods` the load does not make a new method of a
  module of an image active: the program gives the old result.
- Without the names, a specialization that the program compiles at its run
  fails with `UndefVarError` (a closure, a new function, a constant), and a
  struct that is defined again gives the old result with no error.
- After the install of a name the loader writes into two internals of Julia:
  the first world of the new partition (the world of the images), and the mark
  that the replace put on the methods of the module. Without them the stock
  check refuses the code of the file. The limit: a package file that the
  program loads after the file of changes is checked as if the new names were
  in the first image.
- The list of new code must be a global. The runtime does not keep it alive.
- The scripts take each new code instance of their process, also those of their
  own functions. A mechanism takes only the code of the program.

## Not in the probe

The cone of a changed type at the size of the test project, a method that an
edit deletes, `using`, `import` and `export`, a second edit after the first one,
a write by a fork of a process that stays, and the load at the start of the
executable itself.
