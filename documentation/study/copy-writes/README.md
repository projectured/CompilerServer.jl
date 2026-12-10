# What a copy of a process writes

> **Kind:** study · **For:** developer · **Status:** snapshot 2026-12-10 · **Stands on:** [requirements.md](../../requirement/requirements.md)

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
- The memory of the C heap has no finer split.
- One thread, Linux, x86-64.

## How to run

```bash
# five small actions in a process with about 200 MB of small objects; needs no project
julia --startup-file=no --threads=1 --gcthreads=1,0 copy_writes.jl OUT toy

# the fast parts of a test suite of projectured-julia, in a worktree of it
julia --startup-file=no --threads=1 --gcthreads=1,0 --project=environment/all \
    copy_writes.jl OUT suite ProjecturedKernelTest test_kernel --limit 30 --skip test_supervised_runs --warm

python3 report.py OUT --parts --fields
```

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

## What can be avoided

| Write of a copy | Share | Way to avoid it | Needs a change of Julia |
|---|---|---|---|
| The work of the compiler | 85 % to 90 % of a kernel copy that compiles | the parent holds the compiled code before the copy | no |
| Header bits of old objects | 22 % of the rest, when the parent takes no care | the parent runs one full and two quick collections before the copy | no |
| Pool pages with equal content, by an automatic full collection | a part of the 18 % to 31 % of the rest | the copy calls `jl_gc_enable_auto_full_collection(0)` | no |
| Pool pages with equal content, by `GC.gc()` in a test, and by a quick collection | the other part | the collector of a copy leaves each object of the parent alone, as it leaves an image object alone | yes |
| A new object in a free cell of a page of the parent | 26 % to 34 % of the rest; about 60 % of these bytes are new content | the copy puts each new object on a new page | yes |
| Fields of old objects, image objects | 0.6 % of the rest | nothing to gain | |
| The C heap | 20 % to 38 % of the rest | not examined | |

CPython has the two changes of Julia as one call, `gc.freeze()`, for a server
that makes its workers by `fork`.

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

## Not measured

- A parent that compiles the code of a part and does not run the part.
- A parent that holds the compiled code of each part of a suite: its memory,
  and the time of its compile on one thread.
- A copy that takes its machine code from the store.
- A copy with more than one thread.
- The split of the C heap.

## The files

| File | What it is |
|---|---|
| `copy_writes.jl` | the probe |
| `report.py` | the tables of a run |
| `record/kernel/`, `record/platform/` | the rows of the measure of 2026-12-10: `rows.tsv` and `fields.tsv` for the copies that compile, `warm_rows.tsv` and `warm_fields.tsv` for the copies with code in the parent |
