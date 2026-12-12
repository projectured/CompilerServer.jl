# What a copy of a process writes

> **Kind:** study · **For:** developer · **Status:** snapshots 2026-12-10 and 2026-12-11 · **Stands on:** [requirements.md](../../requirement/requirements.md)

A test process can be a copy that `fork` makes of a process that holds the loaded
program. A copy shares each memory page with its parent until one of them writes
the page. This study measures what a copy writes while it runs a test part, by
kind, and which of the writes can be avoided. It serves R4 (little memory) and
R16 (shared code memory), and it is a measure for R35.

The scripts are no part of the package: they change no file of it, and no test
runs them.

## The answer

- A copy that runs nothing has 0.2 MB alone.
- When the copy compiles what it needs, it has a median of 205 to 225 MB alone
  for a kernel part of projectured-julia, and 567 MB for a platform part. Compile
  work makes 85 % to 90 % of the memory of the kernel copies.
- When the parent holds the compiled code, the copy has a median of 5 to 16 MB
  alone. 14 of 30 kernel parts then need at most 1.5 MB, when the copy has no
  automatic full collection.
- With compiled code in the parent, the collector is the second cause. A full
  collection in a copy writes each pool page of the parent again, with equal
  content.
- A test writes almost nothing into the objects of the parent: a mean of 261
  words into heap objects and 13 words into image objects for each kernel part.
- One parent can hold the code of all 89 fast kernel parts: it compiles the calls
  that copies traced in 200 s. Its copies then have a median of 12.4 MB and a mean
  of 70.3 MB alone, because each collection in a copy writes pages of the large
  heap of the parent.
- A parent that freezes its heap with a small change of the collector halves
  that: a mean of 38.6 MB, and one full collection in a copy writes 12 MB in place
  of 321 MB.
- With a frozen parent, the largest rest is the heap of `malloc`, and almost none
  of it is Julia data. The parent has 1,165 MB of free chunks there after its
  compile. glibc keeps its lists in the free chunks, so a copy changes their links
  on a median of 4.4 MB of pages, and it puts its new data into them.
- A `malloc_trim(0)` after the compile makes the parent about 0.7 GB smaller. The
  collector of Julia does it only when the largest memory of the process grew by a
  quarter. The copies write the same with the trim.
- A parent that also takes each free chunk of its heap of `malloc` before the copies
  takes the rest of the heap away from them: the median copy falls from 11.7 to 4.6
  MB alone, and the sum over the 89 copies from 3.46 to 2.00 GB.
- A parent that empties the leaf cache of the dispatch before its freeze removes
  the largest cost of an apply and of a load in a copy: the apply of a small edit
  then writes 0.5 MB in place of 20.0 MB. It needs no change of Julia: one stock
  insert of a method does it, in 1.8 ms.

## The method

`copy_writes.jl` runs in the parent process P, which loads the test package with
one thread (`--threads=1 --gcthreads=1,0`). For each part and each setting, P
makes two copies of itself:

- **T, the twin.** It runs nothing, so it holds each page as it was at the copy.
- **C, the copy.** It runs the part. Then it waits.

After the part, P reads the page map of C (`/proc/PID/pagemap`). A page that C
has alone (the bit "exclusive", and no file page) is memory of its own. P counts
it as a page of the parent when T has it too, and as a new page when T has not. For
each page of the parent, P reads the content of C and of T through
`/proc/PID/mem`, and gives each word that differs a kind:

| Kind of memory | How P finds it |
|---|---|
| pool | an anonymous page for which `jl_gc_find_taggedvalue_pool` gives a cell, in T or in C: the heap of small Julia objects |
| malloc | the region `[heap]`: the heap of the C code, with the work memory of LLVM and the large arrays |
| anon | each other anonymous page |
| image | a writable page of a package image or of the system image |
| jit | an anonymous page that can run, and the memory file of the JIT |

In a pool page, P asks T and C for the cell at the address, and it reads the
header of the cell in both. A word then has one of these kinds:

| Kind of word | Meaning |
|---|---|
| header bits | the cell holds the same object in T and in C, and only the bits of its header differ |
| old object | the cell holds the same object in T and in C, and a field differs. P names the type and the field |
| new in a free cell | the cell is free in T and holds an object in C |
| cell used again, object freed, free cells | the other cases: the cell holds no object of T in C, or it is free in both |

A pool page has the class `old_field` when a field of an old object changed,
`header` when only header bits of old objects changed beside free space, and
`free_space` when each change is in a cell that held no object at the copy. A
page whose content is equal in T and in C has the class "equal content": C wrote
it, and the bytes are the same at the end.

For a word of an image page, P searches back for the header of its object: the
header of an image object has the permanent bit, and a pointer has not.

### The settings

| Setting | The parent before each copy | The copy |
|---|---|---|
| `plain` | takes no care | as the collector decides |
| `collected` | runs one full and two quick collections, so each live object is old and marked | as the collector decides |
| `collected_no_full` | the same | `jl_gc_enable_auto_full_collection(0)` |

With `--warm`, P makes a middle process M for each part. M runs the part one
time. So M holds the compiled code of the part, and the state that the part
leaves. Then M measures copies of itself that run the part again, in the three
settings (`warm_plain`, `warm_collected`, `warm_collected_no_full`). This stands
for a parent that holds the compiled code before the copy.

### Limits of the method

- "The parent ran the part" gives the parent more than the compiled code: the
  caches of the part are full too. A parent that only compiles is not measured.
- In the setting `plain`, an object that was garbage in the parent can look like
  an old object. So the numbers of `old object` and of the class `old_field` are
  too large there. They are exact in the two settings where the parent collects.
- A word of an image page that is in no object (a table of the code, a slot of
  the linker) gets the label "no header found": 21 % of the image words of the
  kernel run.
- In the heap of `malloc`, the probe finds the kind of each chunk, but not the code that owns
  a chunk of C or C++ data. A small free chunk in the cache of a thread of glibc counts as in
  use.
- One thread, Linux, x86-64.

## How to run

```bash
# five small actions in a process with about 200 MB of small objects; needs no project
julia --startup-file=no --threads=1 --gcthreads=1,0 copy_writes.jl OUT toy

# the fast parts of a test suite of projectured-julia, in a worktree of it
julia --startup-file=no --threads=1 --gcthreads=1,0 --project=environment/all \
    copy_writes.jl OUT suite ProjecturedKernelTest test_kernel --limit 30 --skip test_supervised_runs --warm

python3 report.py OUT --parts --fields

# one parent for all fast kernel parts, with two edits and a frozen parent (needs a Julia
# with jl_gc_freeze for --frozen). `--load` adds a compiler child and a holder for each edit:
# it needs the package CompilerServer on the load path, and an image of the test package that
# holds the recorded calls. `--chain` then gives the holder of an edit a compiler child and a
# holder for the next edit, and `--pairs` measures two copies of the parent that each load a file
julia --startup-file=no --threads=1 --gcthreads=1,0 --project=environment/all \
    copy_writes.jl OUT suite ProjecturedKernelTest test_kernel --skip test_supervised_runs --cold none \
    --ways all_list,all_traced --frozen \
    --edit "ProjecturedKernel.CellModule@source/kernel/cell/ReactiveCell.jl:912"
python3 report.py OUT --settings all_traced_collected,all_traced_frozen --malloc
```

`--empty-leaf` (needs `--frozen`) makes A empty the leaf cache of the dispatch before its freeze.

Run it in a job with a memory limit. The kernel run needs 1.3 GB and 14 minutes.
A platform part can need more than 2 GB in one copy. `--cold SETTING` runs one
of the three settings only. `report.py --pack` writes the runs from the warm
parent as two small tables.

## The measure of 2026-12-10

projectured-julia at `2503bd377`, in a worktree, so no package image holds
recorded calls and each process compiles what it uses. Our Julia
`compiler-server-1.14` at `62c0006b64` (1.14.0-beta2.37). The kernel run: 30 of
the fast parts of `test_kernel`, in even steps through the list, without
`test_supervised_runs`. The platform run: 10 fast parts of `test_platform`, in
even steps, without `test_pane_reader` and `test_external_agent_turn`, and with
the setting `collected` only for the copies that compile. The parent after the
load: about 380 MB resident for the kernel. The rows are in `record/`.

Each number is the memory that one copy has alone when its part ends
(`Private_Dirty` of `/proc/PID/smaps_rollup`), unless a line says another thing.

### The memory of one copy

| Case | Kernel, 30 parts: median (mean, largest) | Platform, 10 parts: median (mean, largest) |
|---|---|---|
| The copy runs nothing | 0.2 MB | 0.2 MB |
| The copy compiles, `plain` | 225 MB (236, 682) | not run |
| The copy compiles, `collected` | 205 MB (226, 715) | 567 MB (544, 1,049) |
| The copy compiles, `collected_no_full` | 215 MB (230, 698) | not run |
| Code in the parent, `warm_plain` | 5.9 MB (35.5, 186) | 6.8 MB (97.1, 516) |
| Code in the parent, `warm_collected` | 15.9 MB (29.3, 163) | 12.6 MB (29.1, 139) |
| Code in the parent, `warm_collected_no_full` | 5.1 MB (23.0, 157) | 6.9 MB (24.4, 139) |

| | Kernel, 30 parts | Platform, 10 parts |
|---|---|---|
| Sum of the copies that compile | 6,780 to 7,069 MB | 5,444 MB |
| Sum of the copies with code in the parent | 690 to 1,065 MB | 244 to 971 MB |
| Time of the parts in copies that compile (of that compile) | 128 to 210 s (118 to 198 s) | 202 s (200 s) |
| Time of the parts with code in the parent | 6.2 to 6.4 s | 1.8 to 2.2 s |
| A part allocates, median: when it compiles, with code in the parent | 355 MB, 1.0 MB | 3,026 MB, 3.8 MB |
| Checks in the copies that compile | 1,399 pass, 0 fail, 0 error | 379 pass, 0 fail, 0 error |
| Checks in the copies with code in the parent | 1,428 pass, 0 fail, 0 error | 379 pass, 0 fail, 0 error |

While the copy compiles, the three settings of the collector give the same sum
within 4 %.

### Where the memory goes when the copy compiles

The pages that the 30 kernel copies have alone, in the setting `collected`:

| Kind of memory | Pages of the parent | New pages | Sum | Share |
|---|---|---|---|---|
| pool | 2,571 MB | 473 MB | 3,044 MB | 45 % |
| malloc | 798 MB | 2,281 MB | 3,079 MB | 45 % |
| anon | 243 MB | 146 MB | 389 MB | 6 % |
| image | 249 MB | 0 | 249 MB | 4 % |
| jit: the new machine code | 0 | 13 MB | 13 MB | 0.2 % |

The machine code is 0.2 %. The cost is the work of the compiler: the objects of
inference in the pool, and the work memory of LLVM in the C heap.

The 30 copies change about 170,000 words in image pages (about 5,650 for each
part), and these words make 249 MB of pages. By the label of the object: the
size and the reference of an `Array` (75,390 words), the elements of a
`SimpleVector` (24,739), a header that enters the list of the image objects that
the collector must trace (about 20,000), and fields of `Method`,
`MethodInstance`, `CodeInstance`, `TypeName` and `Binding`. 35,940 words are in
no object that the search finds. With code in the parent, the 30 copies change
fewer than 400 words in image pages.

### What stays with code in the parent

The pages that the 30 kernel copies have alone, in MB:

| Cause | `warm_plain` | `warm_collected` | `warm_collected_no_full` |
|---|---|---|---|
| pool: a page with equal content | 197 | 264 | 216 |
| pool: only header bits of old objects (class `header`) | 239 | 0.3 | 0.3 |
| pool: a new object in a free cell of a page of the parent (class `free_space`) | 342 | 233 | 233 |
| pool: a field of an old object (class `old_field`) | 39 | 2.2 | 2.2 |
| malloc | 216 | 336 | 210 |
| anon | 21 | 38 | 24 |
| image | 8 | 2 | 2 |
| stack, libraries | 3 | 3 | 3 |
| **Sum** | **1,065** | **878** | **690** |

- **The header bits.** When the parent takes no care, 22 % of the rest is pages
  where only header bits changed. One full and two quick collections in the
  parent before the copy remove them.
- **Equal content.** A full collection clears the mark bit in the header of each
  live old object, and the next mark sets it again (`src/gc-stock.c`). The bytes
  are equal at the end, and each page is a page of the copy.
- **Free cells.** A new object goes first into a free cell of a page that
  exists. The 233 MB of pages hold about 135 to 160 MB of changed words.
- **The fields of old objects.** 7,844 words in 30 parts, 261 for each part:
  the elements of a `Memory{Any}` (3,037), the size and the reference of an
  `Array` (4,497), `TypeMapEntry.max_world` (148).
- **malloc.** In the setting `warm_collected`, some parts have much more in the
  C heap than in the two other settings, with no collection in the copy.
  `test_document_contract` has 24.5 MB of pages of the C heap there, with 19,355
  changed words, against 0.2 and 0.4 MB. The cause is not examined.

The platform sample, with code in the parent and a parent that collects: 244 to
291 MB for 10 copies, of which 160 MB are pool pages of the class `free_space`
and 62 to 110 MB are the C heap. When the parent takes no care, three parts have
192, 224 and 516 MB alone.

### One collection in a copy

A copy that runs one collection and nothing more, in kB:

| The parent | One quick collection | One full collection |
|---|---|---|
| kernel, `plain` | 86,968, of it pool 72,592 | 83,632, of it pool 76,128 |
| kernel, `collected` | 24,672, of it pool 18,680 (18,440 equal) | 82,480, of it pool 76,112 (75,864 equal) |
| platform, `collected` | 26,624, of it pool 20,280 (19,912 equal) | 94,872, of it pool 87,984 (87,636 equal) |

So a full collection in a copy copies the pool heap of the parent, and the
content does not change. Two parts show it. `test_cell_fault_scope` allocates
1.3 MB and calls `GC.gc()` six times: with code in the parent, its copy has
82 to 83 MB alone, and 70 to 73 MB of that are pool pages with equal content.
`test_editor_frame_performance` allocates 11 MB, with one full collection: with
a parent that collects, its copy has 118 MB alone, and 99 MB are pool pages with
equal content. The cause of the 18 MB of equal pages after a quick collection is
not examined.

### Each kernel part

The memory that the copy has alone, in MB. "Compiles" is the setting
`collected`. The last three columns are for the setting
`warm_collected_no_full`.

| part | compiles: MB | s | allocated MB | `warm_plain` MB | `warm_collected` MB | `warm_collected_no_full` MB | s | allocated MB | collections (full) |
|---|---|---|---|---|---|---|---|---|---|
| `test_cell_struct_example` | 88 | 1.6 | 97 | 74.2 | 24.8 | 24.6 | 0.12 | 11.6 | 0 (0) |
| `test_provisional_output` | 88 | 0.8 | 72 | 0.3 | 0.3 | 0.3 | 0.00 | 0.0 | 0 (0) |
| `test_performance_example` | 88 | 1.2 | 81 | 14.4 | 15.9 | 15.6 | 0.04 | 6.1 | 0 (0) |
| `test_iomap_defaults` | 101 | 0.9 | 99 | 0.3 | 0.3 | 0.3 | 0.00 | 0.0 | 0 (0) |
| `test_fault_record` | 116 | 1.8 | 87 | 3.8 | 6.7 | 4.2 | 0.01 | 1.7 | 0 (0) |
| `test_playback` | 117 | 0.9 | 201 | 0.3 | 1.8 | 0.5 | 0.00 | 0.0 | 0 (0) |
| `test_intent` | 130 | 1.3 | 186 | 0.3 | 0.3 | 0.3 | 0.00 | 0.0 | 0 (0) |
| `test_fault_barrier` | 138 | 3.4 | 164 | 92.0 | 22.8 | 22.8 | 0.05 | 14.2 | 0 (0) |
| `test_child_path_computations` | 144 | 2.3 | 267 | 0.3 | 0.3 | 0.3 | 0.00 | 0.0 | 0 (0) |
| `test_suite_runner` | 147 | 3.7 | 226 | 90.4 | 5.9 | 6.0 | 0.04 | 3.5 | 0 (0) |
| `test_kernel_layering` | 153 | 4.2 | 491 | 51.1 | 98.3 | 63.5 | 0.29 | 318.0 | 13 (0) |
| `test_background_work` | 176 | 3.5 | 477 | 16.3 | 17.7 | 16.4 | 0.23 | 6.2 | 0 (0) |
| `test_gesture_recognition` | 181 | 2.5 | 284 | 0.4 | 0.5 | 0.5 | 0.00 | 0.1 | 0 (0) |
| `test_cell_fault_scope` | 198 | 5.5 | 252 | 82.9 | 83.0 | 82.4 | 0.17 | 1.3 | 6 (6) |
| `test_editor_timer` | 204 | 4.5 | 0 | 0.9 | 8.0 | 0.9 | 1.51 | 0.2 | 0 (0) |
| `test_editor_frame_drain` | 206 | 3.2 | 504 | 9.9 | 15.9 | 8.9 | 0.02 | 4.3 | 0 (0) |
| `test_routed_change` | 209 | 5.2 | 452 | 0.6 | 0.4 | 0.4 | 0.00 | 0.1 | 0 (0) |
| `test_reference_builder` | 223 | 2.7 | 323 | 0.6 | 0.6 | 0.6 | 0.00 | 0.2 | 0 (0) |
| `test_editor_frame_performance` | 232 | 5.3 | 634 | 122.4 | 118.1 | 118.1 | 1.45 | 11.2 | 1 (1) |
| `test_cell_struct` | 240 | 6.5 | 308 | 15.9 | 19.1 | 10.0 | 0.02 | 1.9 | 0 (0) |
| `test_selection` | 241 | 3.0 | 387 | 0.8 | 12.6 | 1.0 | 0.00 | 0.2 | 0 (0) |
| `test_reference_pair` | 242 | 4.2 | 471 | 7.9 | 15.8 | 6.8 | 0.01 | 0.7 | 0 (0) |
| `test_editor_fault_barriers` | 254 | 4.6 | 744 | 90.3 | 56.8 | 34.9 | 0.09 | 23.8 | 0 (0) |
| `test_agent_loop` | 274 | 6.7 | 790 | 115.0 | 62.5 | 62.5 | 0.93 | 42.3 | 0 (0) |
| `test_relevance_search` | 305 | 7.2 | 845 | 84.0 | 65.2 | 46.2 | 0.06 | 34.6 | 0 (0) |
| `test_editor_inbox` | 309 | 6.0 | 711 | 1.4 | 18.6 | 1.5 | 0.83 | 0.5 | 0 (0) |
| `test_inversion` | 320 | 4.7 | 695 | 0.8 | 15.7 | 1.2 | 0.00 | 0.3 | 0 (0) |
| `test_gesture_binding` | 349 | 5.2 | 708 | 0.7 | 0.9 | 0.8 | 0.00 | 0.2 | 0 (0) |
| `test_document_contract` | 592 | 9.0 | 1427 | 0.9 | 25.5 | 1.5 | 0.00 | 0.3 | 0 (0) |
| `test_declared_api` | 714 | 15.8 | 1895 | 185.5 | 163.4 | 157.2 | 0.40 | 140.4 | 2 (0) |

### Each platform part

| part | compiles: MB | s | allocated MB | `warm_plain` MB | `warm_collected` MB | `warm_collected_no_full` MB | s | allocated MB | collections (full) |
|---|---|---|---|---|---|---|---|---|---|
| `test_platform_layering` | 215 | 3.6 | 1923 | 191.6 | 138.7 | 138.5 | 1.69 | 1744.1 | 38 (0) |
| `test_projection_template_wirings` | 248 | 5.1 | 1171 | 0.6 | 5.4 | 1.1 | 0.00 | 0.2 | 0 (0) |
| `test_graphics` | 445 | 4.3 | 751 | 0.9 | 1.1 | 0.9 | 0.00 | 0.4 | 0 (0) |
| `test_object_field_to_syntax` | 457 | 9.0 | 2688 | 18.1 | 11.6 | 8.5 | 0.01 | 5.3 | 0 (0) |
| `test_pane_to_widget` | 543 | 27.6 | 4143 | 224.1 | 7.9 | 6.4 | 0.01 | 3.3 | 0 (0) |
| `test_frozen_table_headers` | 591 | 23.6 | 3364 | 6.2 | 8.1 | 7.4 | 0.01 | 4.4 | 0 (0) |
| `test_widget_table_header_levels` | 614 | 29.3 | 4382 | 7.5 | 16.6 | 10.1 | 0.01 | 5.3 | 0 (0) |
| `test_widget_dialog` | 619 | 24.8 | 3946 | 5.3 | 13.5 | 5.7 | 0.01 | 3.1 | 0 (0) |
| `test_conversation_theme` | 663 | 10.2 | 2297 | 1.5 | 23.7 | 2.2 | 0.01 | 0.6 | 0 (0) |
| `test_widget_point` | 1049 | 64.3 | 8181 | 515.5 | 64.8 | 62.9 | 0.06 | 44.9 | 0 (0) |

## The measure of 2026-12-11: how the parent gets the code, and a frozen parent

The same commits as on 2026-12-10. The runs K1, K2 and P1 use our Julia. The runs F1 and P2
use a probe Julia: the same commit with one change of the collector on a local branch,
`jl_gc_freeze` (section "The frozen parent"). The probe has three options for this:

- `--ways` names how the parent gets the compiled code. `each_ran`: a middle process for each
  part runs the part one time, as `--warm`. `each_traced`: a middle process for each part
  compiles the calls that a copy of it compiled while the copy ran the part with a compile
  trace; no part runs in the middle process. `all_traced`: one parent A, a copy of P, compiles
  the traced calls of all parts. `all_list`: A compiles the recorded list of calls of the test
  package. A compiles each call as the compile ahead package of projectured-julia does.
- `--edit Module.Path@file:line`: a process E, a copy of A, evaluates the definition at that
  line again, compiles the calls again, and measures a copy of itself for each part.
- `--frozen`: A freezes its heap and measures a copy for each part again. Each E freezes after
  its compile.

### One middle process for each part, or one parent for all parts

The kernel, 89 fast parts without `test_supervised_runs` (K2), and 30 of them (K1). Each part
passes in each setting. The setting `collected`:

| | ran, one for each part | traced, one for each part | traced, one for all | list, one for all |
|---|---|---|---|---|
| calls; calls that resolve | | | 5,201; 5,071 | 5,175; 4,935 |
| compile in the parent | | | 200 s, after 333 s of traces | 214 s |
| the parent has of its own | | | 1.24 GB | 1.77 GB |
| a copy alone: median | 0.9 MB | 12.1 MB | 12.4 MB | 21.7 MB |
| a copy alone: mean | 20.5 MB | 30.9 MB | 70.3 MB | 82.5 MB |
| a copy alone: largest | 169 MB | 145 MB | 414 MB | 461 MB |
| compile in the copy: mean | 0.01 s | 0.02 s | 0.03 s | 0.05 s |

A parent for all parts has a large heap. Each collection in a copy then writes many of its
pages: one quick collection 89 MB and one full collection 327 MB with the traced calls, 109 MB
and 402 MB with the list. So the mean copy has 3.5 to 4 times the mean of a middle process for
each part. Of the 89 parts, some run up to 22 full collections.

The platform, 10 parts (P1), the setting `collected`: with a middle process that ran the part,
a copy has a median of 12.8 MB and a mean of 42.1 MB alone; with the traced calls, 44.2 MB and
71.0 MB, and the copy compiles a mean of 0.10 s.

### The copy of a copy after an edit

Two edits of `source/kernel/cell/ReactiveCell.jl`, each evaluated again with the same text:
`Base.show` at line 912, and `Base.getindex` at line 315, a low method. After the edit, E
compiles the calls again: 17 to 19 s for line 912, 102 to 109 s for line 315. E then has 1.5
to 1.8 GB of its own. The copies of E have about the same memory as the copies of A.

### The apply of an edit alone

The run A1: the kernel, the way `all_list`, two parts, the probe Julia. The parent A compiled
the list in 183 s and has 1.70 GB of its own. For each of the two edits, a copy of A evaluates
the definition and compiles nothing. The rows are `apply_list_SETTING` in
`record/kernel-apply/all-list.tsv`.

| | line 912, `Base.show` | line 315, `Base.getindex` |
|---|---|---|
| the time of the apply | 17 ms | 39 ms |
| the copy has alone | 20.1 MB | 57.1 MB |
| of that, pool pages of the parent | 19.8 MB | 44.3 MB |
| of that, `malloc` pages of the parent | 0.2 MB | 10.9 MB |
| words: `TypeMapEntry.max_world` | 48,451 | 48,451 |
| words: `CodeInstance.max_world` | 10 | 4,448 |
| words: `MethodInstance.backedges` | 11 | 3,745 |
| words: elements of a `Memory{Any}` | 15 | 10,163 |
| then the compile again in the same process | 15.5 s | 94.1 s |
| that process has alone after the compile | 1.19 GB | 1.54 GB |

A frozen parent gives the same numbers: 20.1 and 57.1 MB.

- Each apply ends each entry of the leaf cache of the dispatch, and makes the cache empty:
  `invalidate_leafcache` (`src/gf.c:3151` of Julia) stores the last world into each of its
  48,451 entries. These stores make 19.6 MB of pages private. That is 95 % of the pages of the
  edit of line 912.
- The edit of line 912 ends 10 code instances. The edit of line 315 ends 4,448, and it changes
  the lists of callers of 3,745 method instances. The free of these lists writes 10.9 MB of the
  heap of `malloc`.
- A process that only applies an edit has 1/60 to 1/28 of the memory of a process that also
  compiles the ended code again.

Not measured: a part in a copy of a process that applied an edit and did not compile. That
part compiles the ended code that it needs.

### A holder that loads what a compiler child wrote

The run H1: the kernel, 10 parts, the two edits, the probe Julia, the option `--load`. The image
of the test package holds the recorded calls of its parts (the preference `precompile_calls =
"recorded"`), so the parent A compiles nothing: the list takes 0.5 s, and A has 251 MB of its
own. Its freeze of 166 MB takes 113 ms.

For each edit:

1. A compiler child, a copy of A, applies the edit, compiles again each specialization whose
   code of an image ended, and gives its changes to Julia. Its exit writes a file of changes,
   with the functions of `src/changes.jl` of this package.
2. A new process links the file.
3. A holder B, a copy of A, loads the file. It evaluates no definition and compiles nothing.
   Then it freezes its heap, and it makes a copy for each part.

| | line 912, `Base.show` | line 315, `Base.getindex` |
|---|---|---|
| the compiler child: the apply | 7 ms | 17 ms |
| specializations that it compiles again | 5, in 13.9 s | 1,898, in 89.5 s |
| the child, from its start to its end | 28.1 s | 125.9 s |
| the child has alone before its exit | 1.14 GB | 1.36 GB |
| its largest resident memory, above the 700 MB of A | 1.24 GB | 2.58 GB |
| the file: methods, code instances, size of `Changes.so` | 1, 55, 1.3 MB | 1, 4,882, 15.1 MB |
| the link | 0.08 s | 0.10 s |
| the load in the holder | 11.3 ms | 44.7 ms |
| code instances of the file that are valid after the load | 60 of 65 | 4,669 of 4,674 |
| compile in the holder | 0 ms | 0 ms |
| the holder has alone after the load | 32.4 MB | 71.7 MB |
| the holder has alone after its freeze | 41.6 MB | 79.7 MB |
| for compare: a copy that only applies the edit | 19.9 MB | 37.8 MB |
| for compare: a process that applies and compiles by itself | 1.08 GB | 1.30 GB |

The 10 parts, each in a copy of a frozen parent:

| the parent | a copy alone: median / mean | the time of the parts: sum | parts that pass |
|---|---|---|---|
| A, with no edit | 27.4 / 41.0 MB | 1,481 ms | 10 |
| the holder B of line 912 | 28.3 / 39.4 MB | 1,516 ms | 10 |
| the holder B of line 315 | 27.7 / 39.9 MB | 1,553 ms | 10 |
| the process E of line 912, which compiled by itself | 44.0 / 45.9 MB | 1,639 ms | 10 |
| the process E of line 315 | 49.8 / 56.7 MB | 1,687 ms | 10 |

- A holder gets the version of an edit by a load of 11 to 45 ms, with no evaluation and no
  compile. A part of that holder has the memory and the time of a part of A.
- The load writes more than the apply alone: 32 and 72 MB against 20 and 38 MB. For line 315
  the pages are 32.7 MB of the pool of the parent, 11.9 MB of its `malloc` heap, 11.7 MB of
  other memory, and 8.0 MB of the mapped file.
- The compiler child holds the cost: 1.1 to 1.4 GB of its own, and 28 to 126 s. It compiles
  the ended code two times: one time when it compiles again, and one time when its exit writes
  the machine code of the file.
- With the code in an image, the parent A has 251 MB of its own. The parent of the run A1,
  which compiled the list by itself, had 1.70 GB.
- 5 code instances of each file do not pass the check of the load. The run did not examine
  them. Each part passes.

### A chain of loads, and two holders with one parent

The run H2: the run H1 again, with the options `--chain` and `--pairs`.

**The chain.** The holder B of line 912 gets a compiler child of its own for line 315. A holder
C, a copy of B, loads the file of that child. So C has the two edits from two files, and it
evaluated no definition. B puts the module of the file that it loaded into the list of the
loaded modules, as the stock loader does for a package (`register_changes_module!`). The file of
the child then names that module as a requirement. The writer of Julia refuses an object of an
image that the file does not require. The run did not try the chain with no such entry.

| line 315, `Base.getindex` | C, on the holder B of line 912 | a holder on A, in the same run |
|---|---|---|
| the compiler child: the apply | 11 ms | 17 ms |
| specializations that it compiles again | 1,898, in 88.0 s | 1,898, in 88.2 s |
| the child, from its start to its end | 124.0 s | 123.8 s |
| the child has alone before its exit | 1.31 GB | 1.21 GB |
| its largest resident memory, above that of its parent | 2.54 GB | 2.53 GB |
| the file: methods, code instances, size of `Changes.so` | 1, 4,882, 15.1 MB | 1, 4,882, 15.1 MB |
| the load in the holder | 35.4 ms | 44.7 ms |
| code instances of the file that are valid after the load | 4,669 of 4,674 | 4,669 of 4,674 |
| compile in the holder | 0 ms | 0 ms |
| the holder has alone after the load | 48.8 MB | 71.1 MB |
| the holder has alone after its freeze | 56.5 MB | 79.2 MB |
| a copy that only loads has alone | 45.8 MB | 68.2 MB |
| words `TypeMapEntry.max_world` that the load stores | 32 | 8,210 |
| the 10 parts, a copy alone: median / mean | 28.3 / 40.0 MB | 28.2 / 39.5 MB |
| the time of the 10 parts: sum | 1,585 ms | 1,513 ms |
| parts that pass | 10 | 10 |

- A load on a holder that loaded before works. The compiler child of a holder costs the same as
  the compiler child of A.
- The second load writes 22 MB less than the same load on A. The first load ended each entry of
  the leaf cache of the dispatch and emptied the cache, so the second load finds 32 entries in
  the place of 8,210. One load in a chain pays for the leaf cache, and no load below it.
- In this run, B has 39.0 MB alone after its freeze, and C has 56.5 MB alone. A, B and C
  together hold the three versions.

**The pairs.** A makes two copies of itself at the same time. Each loads one file of changes,
as two holders with one parent. The table gives the pages that each of the two has alone at the
same address.

| the two files | equal content | other content | only one of the two has the page alone |
|---|---|---|---|
| line 912 and line 912 | 29.7 MB | 0.3 MB | 0.0 MB |
| line 315 and line 315 | 58.4 MB | 9.7 MB | 0.0 MB |
| line 912 and line 315 | 22.1 MB | 7.6 MB | 0.3 MB and 38.2 MB |

- Two holders that load the same file write the same pages: 86 to 99 % of the pages that each
  has alone have equal content in the other. In the 9.7 MB of the pages with other content,
  41,338 words differ, about 17 words in a page. The run did not examine these words.
- Two holders that load two different files have 22.1 MB of equal content, each alone. 19.4 MB
  of that are pages of the pool, which is the end of each entry of the leaf cache. The other
  parts are 1.4 MB of the `malloc` heap, 0.8 MB of the images and 0.4 MB of other memory.
- So two holders with one parent share what the parent holds, and nothing of their loads.

### The frozen parent

`jl_gc_freeze` collects, then gives each live object the header bits that the collector gives
an object of an image that no write reached: the mark never traces such an object, and the
write barrier remembers it at the first store into it. The pages of these objects leave the
lists of the sweep, so no later collection writes them, and a new object goes to a new page.
The run F1 repeats K2 with the freeze. In the same parent A of the way `all_traced`:

| | collected | frozen |
|---|---|---|
| a copy alone: median / mean / largest | 12.7 / 69.4 / 414 MB | 10.8 / 38.6 / 287 MB |
| the sum over the 89 copies | 6.18 GB | 3.43 GB |
| the pool pages of the parent: mean | 39.1 MB | 4.4 MB |
| the `malloc` pages of the parent: mean | 22.8 MB | 22.2 MB |
| one quick / one full collection in a copy | 87 / 321 MB | 13 / 12 MB |
| the time of the copies: sum | 26.9 s | 15.5 s |

The freeze of 309 MB took 291 ms. With the list, the sum falls from 7.32 to 4.02 GB. After an
edit, E freezes its new objects (74 MB or 152 MB, in 34 to 79 ms), and its copies have a mean
of 36.5 to 45.3 MB. With a frozen parent, the largest part of a copy is the `malloc` pages of
the parent. A copy also runs faster, because its collections do not trace the frozen heap.

The run P2 does the same for the platform: 300 fast parts, without `test_pane_reader` and
`test_external_agent_turn`, the way `all_traced`, with the two edits. The traces of the 300 parts
took 2.8 hours and gave 57,824 calls; A compiled them in 28 minutes and then had 4.21 GB of its
own. The freeze of 1.60 GB took 2.3 s. Each part passes in each setting (20,482 checks). In the
same parent A:

| | collected | frozen |
|---|---|---|
| a copy alone: median / mean / largest | 53.9 / 250 / 1,861 MB | 27.8 / 133 / 1,088 MB |
| the sum over the 300 copies | 75.1 GB | 39.9 GB |
| the pool pages of the parent: mean | 176 MB | 24 MB |
| the `malloc` pages of the parent: median / mean | 17.6 / 58.5 MB | 13.5 / 42.7 MB |
| one quick / one full collection in a copy | 361 / 1,525 MB | 18 / 14 MB |
| the time of the copies: sum | 190 s | 166 s |

After the edit of line 912, E compiled again in 0.06 s; after the edit of line 315, in 24
minutes, and E then had 4.31 GB of its own. E froze 295 MB or 1.02 GB, and its copies have a
median of 27.9 and 28.6 MB and a mean of 124 and 127 MB. So the freeze halves the platform
copies too, and the `malloc` pages of the parent are then the largest part of the median copy.
The run did not try `--hold` on the platform.

### What the copies write in the heap of malloc

The run M1 repeats the way `all_traced` of F1, with no edit. For each word that a copy changed
in the region `[heap]`, the probe finds the chunk of glibc that holds the word in the twin. It
walks the chunks by their size words, and the flag of the next chunk tells whether a chunk is
in use. The walk finds the same count of free chunks as `mallinfo2` (39,062 against 39,063). A
chunk in use is a big object of the collector when it has an object header at the place that
the collector uses, and an array of the collector when it holds the elements of a `Memory` in
the list `mallocarrays` of the twin. The other chunks in use hold the data of the C and C++ code.

The heap of the parent A has 1,324 MB in 204,737 chunks, and 1,165 MB of it is free, in 39,062
chunks. Each page of the heap that a copy changed goes to the kind of chunk with the most changed
words in the page. For the 89 copies of the frozen parent, in MB:

| kind of chunk | pages: median / mean / largest | words: median / mean |
|---|---|---|
| free: its links (the first 4 words) | 4.4 / 5.9 / 12.5 | 0.03 / 0.08 |
| free: the rest | 2.3 / 16.8 / 133.3 | 0.32 / 8.40 |
| in use: C and C++ data | 2.4 / 3.2 / 8.9 | 0.07 / 0.15 |
| in use: big objects and arrays of the collector | 0.1 / 0.3 / 2.1 | 0.00 / 0.00 |
| the size words of a chunk | 0.1 / 0.2 / 1.4 | 0.00 / 0.03 |

The collected parent gives the same numbers: the freeze does not change the heap of `malloc`.

- glibc keeps the links of its lists in the free chunks. A `malloc` or a `free` of a copy changes
  the links of other free chunks, on pages all over the heap of the parent: a median of about 4
  words for each page.
- A copy puts its new data into the free chunks of the parent: 97 % of the changed words of the
  heap are there. A small block of new data in a free chunk gets the copy a whole page.
- The collector writes almost nothing there: 0.1 MB of pages for the median copy.
- The C and C++ data in use is the third part. Few of these chunks start with a pointer into a
  library, as a C++ object with virtual functions does.

So with a frozen parent, the free memory of `malloc` in the parent is the main cost of a copy.

The run M2 repeats M1 with the option `--trim`, and it records the heap of the parent:

- The free memory comes from the compile. While A compiles the 5,201 calls, its heap of
  `malloc` grows from 41 to 1,024 MB, and A gets 989 MB of its own there, of 1,401 MB.
- The collector of Julia calls `malloc_trim(0)` after a full collection, but only when the
  largest memory of the process (`maxrss`) grew by a quarter since its last trim. In M2 this
  occurred in the full collections of the freeze: A gave 766 MB of its heap back, and its own
  memory fell from 1,516 to 735 MB. In M1 it did not occur, and A kept 1,436 MB.
- A `malloc_trim(0)` of A before each copy then took 8 ms and gave 34 MB more back.
- The copies do not change. Alone, median / mean / largest: 12.3 / 37.8 / 236 MB in M1, where
  A kept its free memory; 11.9 / 38.1 / 264 MB in M2 frozen; 12.0 / 38.4 / 257 MB with the trim
  before each copy. The trim gives back only the pages inside a free chunk. The first page of a
  free chunk keeps the links, and a free chunk that is smaller than a page stays.

So a `malloc_trim(0)` after the compile makes the parent about 0.7 GB smaller, but the copies
write the same.

The run M3 repeats M1 with the option `--hold`. Before each copy, the frozen parent A calls
`malloc_trim(0)`, then it takes each free chunk of its heap with a `malloc` of the exact size of
the chunk, and it keeps the chunks. A `malloc` writes no byte of the chunk that it gives, so the
pages that the trim gave back stay with the system. The lists of glibc are then empty, and a copy
takes its new memory at the end of the heap, on new pages, packed together. The first hold took
37,171 chunks (884 MB) in 10 passes and 135 ms, and left 6 free chunks. The parent did not grow:
its own memory went from 842 to 809 MB. In the same parent A, alone, in MB:

| | frozen | frozen and held |
|---|---|---|
| a copy: median / mean / largest | 11.7 / 38.9 / 290 | 4.6 / 22.5 / 195 |
| the sum over the 89 copies | 3,458 | 2,001 |
| the `malloc` pages of the parent: median / mean | 10.0 / 27.2 | 2.8 / 4.0 |
| new `malloc` pages: median / mean | 0.0 / 1.0 | 0.3 / 8.0 |
| one quick / one full collection in a copy | 12.7 / 13.7 | 7.7 / 6.5 |
| the time of the copies: sum | 17.2 s | 17.6 s |

The links and the free chunks of the parent leave the copies. The new data of a copy moves to new
pages, where it takes less room. The rest of the heap of `malloc` is the C and C++ data in use
(a median of 1.7 MB of pages). The rest of a copy is mostly the pool: new objects in the free
cells of pool pages of the parent (a mean of 7.4 MB), probably pages that the parent got after
its freeze, because the freeze takes the pages that it freezes out of the lists of the allocator.

## The measure of 2026-12-12: a parent that empties the leaf cache

The probe H5 of the plan `the-probes-show-whether-a-tree-of-holders-holds.md` of the branch
`one-server`. The run H2 showed that a load in a holder ends each entry of the leaf cache of the
dispatch, and that this writes about 20 MB of pages in each holder. The entries are small and
lie in many pages. Julia ends them at each insert of a method that shadows a cached method
instance, and then it empties the cache (`invalidate_leafcache` in `src/gf.c`).

With the option `--empty-leaf`, the parent A empties the cache before its freeze, with the
stock insert of a method: a new method shadows a cached method instance of a method that only
this step defines. Then each later insert in a copy of A finds an empty cache.

Three runs, each the run H2 with no chain: one run with no empty step (`base`), and two runs
with it (`empty-1`, `empty-2`). Each run takes 5 minutes. A number of `empty-2` is in
parentheses where it differs from `empty-1`.

**The parent A.**

| | base | with the empty step |
|---|---|---|
| entries of the leaf cache before the step, after it | 8,210 | 8,210, 0 |
| the time of the step | | 1.8 ms (1.7 ms) |
| the memory of its own that the step adds | | 24 kB |
| the freeze: the bytes of the pages that hold a live object | 173 MB | 130 MB |
| A has of its own after the freeze | 277.6 MB | 237.4 MB (236.2 MB) |
| the live bytes after the freeze | 43.4 MB | 42.7 MB |

**A copy of A that only applies an edit, or only loads its file.**

| | line 912, base | line 912, empty | line 315, base | line 315, empty |
|---|---|---|---|---|
| the apply alone: the copy has alone | 20.0 MB | 0.5 MB | 37.3 MB | 18.8 MB (18.6 MB) |
| the apply alone: words `TypeMapEntry.max_world` that it stores | 8,210 | 30 (31) | 8,210 | 30 (31) |
| the load alone: the copy has alone | 29.9 MB | 11.0 MB (11.2 MB) | 68.1 MB | 49.7 MB (49.4 MB) |
| the load alone: words `TypeMapEntry.max_world` that it stores | 8,218 | 47 (48) | 8,218 | 47 (48) |

The rest of the apply of line 315, 18.8 MB, is 8.2 MB of other memory, 6.8 MB of the heap of
`malloc`, 3.4 MB of the pool and 0.4 MB of the images. The edit makes the code of 1,898
method instances stale, and the apply ends that code.

**The compiler child and the holder B.**

| | line 912, base | line 912, empty | line 315, base | line 315, empty |
|---|---|---|---|---|
| the compiler child: the apply | 7 ms | 1 ms | 17 ms | 11 ms |
| the compiler child: the compile | 14.1 s | 14.1 s | 89.3 s | 88.6 s (91.0 s) |
| the compiler child has alone before its exit | 1.13 GB | 1.11 GB | 1.18 GB | 1.29 GB (1.37 GB) |
| the load in the holder | 11.0 ms | 4.4 ms | 41.2 ms | 35.0 ms (35.2 ms) |
| entries of the leaf cache before the load | 8,218 | 47 (48) | 8,218 | 47 (48) |
| the holder has alone after the load | 31.6 MB | 12.8 MB (12.9 MB) | 71.3 MB | 52.9 MB (52.5 MB) |
| the holder has alone after its freeze | 39.3 MB | 19.9 MB (20.0 MB) | 79.2 MB | 60.8 MB (60.4 MB) |
| code instances of the file that are valid | 60 of 65 | 60 of 65 | 4,669 of 4,674 | 4,669 of 4,674 |

The memory of the compiler child varies between the runs: the runs H1 and H2 gave 1.14 to 1.36
GB for the same child. So the empty step does not change it.

**The 10 parts, each in a copy of a frozen parent.**

| the parent | base: alone, median / mean; time | empty-1 | empty-2 |
|---|---|---|---|
| A | 28.6 / 40.9 MB; 1,526 ms | 29.6 / 36.4 MB; 1,493 ms | 29.7 / 36.3 MB; 1,528 ms |
| the holder of line 912 | 29.1 / 39.3 MB; 1,507 ms | 28.9 / 37.4 MB; 1,547 ms | 29.2 / 37.4 MB; 1,539 ms |
| the holder of line 315 | 28.5 / 39.7 MB; 1,528 ms | 28.4 / 38.1 MB; 1,527 ms | 28.5 / 38.0 MB; 1,576 ms |

Each part passes in each run.

- A small part has 0.4 to 0.9 MB more alone in a copy of a parent with the empty cache. The
  copy fills its own leaf cache.
- `test_cell_example` inserts a method. In a copy of A of the base run it ends the 8,210
  entries and has 68.3 MB alone; with the empty step it has 49.6 MB alone.
- `test_kernel_layering` and `test_search_query` have 10 to 18 MB less alone with the empty
  step, and they end no entry. They collect more often in these copies: `test_search_query`
  collects 1 time in place of 0, and `test_kernel_layering` 12 times in place of 9.
- The time of the 10 parts changes by less than 3 %.

**Two copies of A that each load a file.** The pages that each has alone at the same address,
with equal content:

| the two files | base | empty-1 | empty-2 |
|---|---|---|---|
| line 912 and line 912 | 29.9 MB | 10.9 MB | 11.1 MB |
| line 912 and line 315 | 22.5 MB | 3.3 MB | 3.5 MB |
| line 315 and line 315 | 58.5 MB | 40.0 MB | 39.7 MB |

- The empty step removes the end of the leaf cache from each apply and each load: 19 MB in
  each copy. What stays grows with the edit: 0.5 MB for the apply of an edit that makes the
  code of 5 method instances stale, and 18.8 MB for one that makes 1,898 stale.
- Two holders with different files now share 3.3 MB of equal pages, in place of 22.5 MB.
- The empty step also frees pages of A. After the freeze, A has 0.7 MB fewer live bytes and
  42 MB fewer pages that hold a live object. The likely cause: many entries of the leaf cache
  were the only live objects of their pages. The probe did not examine each page.
- A holder empties its cache again by its load. The code that it runs after the load adds 47
  entries before its next copy.

## What can be avoided

| Write of a copy | Share | Way to avoid it | Needs a change of Julia |
|---|---|---|---|
| The work of the compiler | 85 % to 90 % of a kernel copy that compiles | the parent holds the compiled code before the copy | no |
| Header bits of old objects | 22 % of the rest, when the parent takes no care | the parent runs one full and two quick collections before the copy | no |
| Pool pages with equal content, by an automatic full collection | a part of the 18 % to 31 % of the rest | the copy calls `jl_gc_enable_auto_full_collection(0)` | no |
| Pool pages with equal content, by `GC.gc()` in a test, and by a quick collection | the other part | the collector of a copy leaves each object of the parent alone, as it leaves an image object alone | yes |
| A new object in a free cell of a page of the parent | 26 % to 34 % of the rest; about 60 % of these bytes are new content | the copy puts each new object on a new page | yes |
| Fields of old objects, image objects | 0.6 % of the rest | nothing to gain | |
| The heap of `malloc`: links and new data in the free chunks of the parent | 20 % to 38 % of the rest; with a frozen parent, the largest part | the parent trims its heap of `malloc` and takes each free chunk before a copy (`--hold`, 135 ms) | no |
| The heap of `malloc`: C and C++ data in use | a median of 2.4 MB of a copy | not examined | |
| The end of each entry of the leaf cache of the dispatch, at an apply or a load | 19 MB of each copy that inserts a method | the parent empties the cache before its freeze (`--empty-leaf`, 1.8 ms) | no |

CPython has the two changes of Julia as one call, `gc.freeze()`, for a server
that makes its workers by `fork`. The probe Julia has them as one call too,
`jl_gc_freeze`: the section on the frozen parent measures it.

## Seen, and not examined

- `test_editor_timer` throws an exception in each copy that compiles (the probe
  counts it as -1 pass), and it passes its 28 checks in each copy with code in
  the parent. So the copies with code in the parent count 29 more checks.
- In the first platform run, the copies of `test_pane_reader` and of
  `test_external_agent_turn` had 2.0 GB and 2.2 GB alone when they compiled, and
  the job reached its limit of 3 GB. The second run left these two parts out.
- For the platform copies that compile, the count by the page map (6,294 MB)
  is above the count of the system (5,444 MB). The job ran at its limit.
- An earlier measure (2026-12-01, stock Julia 1.13.1, a test image with recorded
  calls) gave a median of 50 MB for a kernel copy. Its copies compiled 27 s of
  163 s.
- The memory of its own of the parent A of the way `all_traced` was 1.24 GB in
  K2 and 653 MB in F1, with the same calls. A short check with 2 kernel parts
  gave 787 MB for the parent of the way `all_list`, against 1.77 GB in K2 and F1.
  The probable cause is the trim of the collector, which occurs in some runs and
  not in others (the section on the heap of `malloc`). The probe did not record
  the heap in these runs.
- In the way `traced`, a middle process for each kernel part gives a median copy
  about 10 MB more than the way `ran`, mostly in the `malloc` pages of the parent.
- In the two runs with the empty step, the resident memory of A is 45 MB more than in
  the base run, before the step and with the same memory of its own. The collector of
  Julia gives a free page back with `MADV_FREE`, and such a page stays resident until the
  kernel needs it. The probe does not record these pages.
- A copy of a parent with the empty cache collects more often in two large parts. The
  probe did not examine the rule of the collector that decides it.

## Not measured

- A copy that takes its machine code from the store.
- A copy with more than one thread.
- Which part of the compile leaves the free memory in the heap of `malloc`: LLVM or the
  runtime of Julia.
- Which code owns the C and C++ data in use that a copy writes.

## The files

| File | What it is |
|---|---|
| `copy_writes.jl` | the probe |
| `report.py` | the tables of a run |
| `record/kernel/`, `record/platform/` | the rows of the measure of 2026-12-10: `rows.tsv` and `fields.tsv` for the copies that compile, `warm_rows.tsv` and `warm_fields.tsv` for the copies with code in the parent |
| `record/kernel-each/`, `record/kernel-all/`, `record/kernel-all-frozen/`, `record/platform-each/`, `record/platform-all-frozen/` | the rows of the runs K1, K2, F1, P1 and P2 of 2026-12-11, packed by `report.py --pack` |
| `record/kernel-malloc/`, `record/kernel-malloc-trim/`, `record/kernel-malloc-hold/` | the rows of the runs M1, M2 and M3 of 2026-12-11; `report.py record/kernel-malloc --malloc` gives the tables |
| `record/kernel-load/` | the rows of the run H1 of 2026-12-11, as the probe wrote them: `all-list.tsv` with the rows `load_child_list` (the compiler child) and `load_list_frozen` (a copy that only loads), `child-list-K.tsv` (the facts of the compiler child), `load-list-K.tsv` (the holder and its parts) and `edit-list-K.tsv` (the process that compiles by itself) |
| `record/kernel-chain/` | the rows of the run H2 of 2026-12-11, as the probe wrote them: the files of `record/kernel-load/` again, with the rows `pair_list_frozen` in `all-list.tsv` (two copies that each load a file; the name `1+2` gives the two edits), the rows `chain_child_list` and `chain_list_frozen` in `load-list-1.tsv` (the compiler child of the holder, and a copy of the holder that only loads), `child-chain-list-1.tsv` (the facts of that compiler child) and `chain-list-1.tsv` (the holder C and its parts) |
| `record/kernel-empty-leaf/` | the rows of the three runs of 2026-12-12 for the probe H5, as the probe wrote them: `base/` with no empty step, `empty-1/` and `empty-2/` with it. Each folder has the files of `record/kernel-load/`; `all-list.tsv` has the row `all_list_empty_leaf` of the step, and `load-list-K.tsv` the count `leaf_entries_before` of the holder |
| `record/kernel-apply/` | the rows of the run A1 of 2026-12-11, as the probe wrote them: `all-list.tsv` with the rows `apply_list_SETTING` of a copy that only applies an edit, and `edit-list-K.tsv` for each edit, with the memory of the process after the edit (`applied_`) and after its compile (`after_`) |
