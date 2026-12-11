# The tables of a run of copy_writes.jl.
#
#     python3 report.py OUT [--parts] [--fields] [--malloc] [--pack] [--settings S1,S2,...]
#
# OUT holds `rows.tsv` and `fields.tsv` of the run with copies that compile, and for the runs
# from a parent that holds the code either the files that the probe writes (`warm-N.tsv`,
# `traced-N.tsv`, `all-WAY.tsv`, `edit-WAY-K.tsv`), or `warm_rows.tsv` and `warm_fields.tsv`.
# The setting of a row of `edit-WAY-K.tsv` starts with `editK_WAY`. `--pack` writes the two
# files from the others: one row for each setting and part, and one row for each setting and
# field. Each table gives the median, the mean and the largest value over the parts, for each
# setting; `--settings` names the settings of the tables. `--parts` adds one line for each part,
# `--fields` adds the words that changed inside an object of the parent, and `--malloc` the
# words that changed in the heap of malloc, by the chunk of glibc that holds them.
import collections
import csv
import glob
import os
import re
import statistics
import sys

out = sys.argv[1]
SPECIAL = ("(nothing)", "(one quick collection)", "(one full collection)")
PARENTS = ("(parent)", "(middle process)")
KINDS = ["pool", "malloc", "anon", "image", "jit", "stack", "library"]


def read_wide(path):
    with open(path) as file:
        return [{key: (value if key in ("setting", "part") else int(value or 0)) for key, value in row.items()}
                for row in csv.DictReader(file, delimiter="\t")]


rows = read_wide(out + "/rows.tsv") if os.path.exists(out + "/rows.tsv") else []
warm = {}
warm_fields = collections.defaultdict(collections.Counter)
written = [out + "/" + pattern for pattern in ("warm-*.tsv", "traced-*.tsv", "all-*.tsv", "edit-*.tsv")]
for path in sorted(sum((glob.glob(pattern) for pattern in written), [])):
    edit = re.fullmatch(r"edit-(\w+)-(\d+)\.tsv", os.path.basename(path))
    for line in open(path):
        setting, part, key, value = line.rstrip("\n").split("\t")
        if edit:
            setting = f"edit{edit.group(2)}_{edit.group(1)}" + setting[len("edit"):]
        if key.startswith("field:"):
            warm_fields[setting][key[6:]] += int(value)
        else:
            warm.setdefault((setting, part), {"setting": setting, "part": part})[key] = int(value)
if os.path.exists(out + "/warm_rows.tsv"):
    for row in read_wide(out + "/warm_rows.tsv"):
        warm[(row["setting"], row["part"])] = row
if os.path.exists(out + "/warm_fields.tsv"):
    for line in open(out + "/warm_fields.tsv"):
        setting, key, value = line.rstrip("\n").split("\t")
        warm_fields[setting][key] += int(value)
if "--pack" in sys.argv:
    keys = sorted({key for row in warm.values() for key in row} - {"setting", "part"})
    with open(out + "/warm_rows.tsv", "w") as file:
        file.write("\t".join(["setting", "part"] + keys) + "\n")
        for row in warm.values():
            file.write("\t".join([row["setting"], row["part"]] + [str(row.get(key, 0)) for key in keys]) + "\n")
    with open(out + "/warm_fields.tsv", "w") as file:
        for setting, found in warm_fields.items():
            for key, value in sorted(found.items(), key=lambda item: -item[1]):
                file.write(f"{setting}\t{key}\t{value}\n")
rows.extend(warm.values())

settings = ["plain", "collected", "collected_no_full", "warm_plain", "warm_collected", "warm_collected_no_full"]
for row in rows:
    if row["part"] not in PARENTS and row["setting"] != "trace" and row["setting"] not in settings:
        settings.append(row["setting"])
if "--settings" in sys.argv:
    settings = sys.argv[sys.argv.index("--settings") + 1].split(",")
settings = [setting for setting in settings if any(row["setting"] == setting and row["part"] not in SPECIAL for row in rows)]
megabytes = lambda pages: pages * 4 / 1024


def parts_of(setting):
    return [row for row in rows if row["setting"] == setting and row["part"] not in SPECIAL + PARENTS]


def table(title, value, form="{:9.1f}"):
    print(f"{title:46}", end="")
    for setting in settings:
        values = [value(row) for row in parts_of(setting)]
        print(" | " + form.format(statistics.median(values)) + " " + form.format(sum(values) / len(values)) + " "
              + form.format(max(values)), end="")
    print()


def total(setting, key):
    return sum(row.get(key, 0) for row in parts_of(setting))


print("parts:", {setting: len(parts_of(setting)) for setting in settings})
print("ended:", {setting: total(setting, "ended") for setting in settings})
print("pass, fail, error:", {setting: (total(setting, "pass"), total(setting, "fail"), total(setting, "error")) for setting in settings})
print(f"{'median, mean, largest, for each setting':46}" + "".join(" | " + f"{setting:^29}" for setting in settings))
table("alone, by the system (Private_Dirty) MB", lambda row: row.get("rollup_kb_Private_Dirty", 0) / 1024)
table("alone, by the page map MB", lambda row: megabytes(sum(row.get(f"pages_copied_{kind}", 0) + row.get(f"pages_new_{kind}", 0) for kind in KINDS)))
for kind in KINDS:
    table(f"  {kind}: pages of the parent MB", lambda row: megabytes(row.get(f"pages_copied_{kind}", 0)))
    table(f"  {kind}: new pages MB", lambda row: megabytes(row.get(f"pages_new_{kind}", 0)))
table("pool of the parent: equal content MB", lambda row: megabytes(row.get("pages_equal_pool", 0)))
table("pool of the parent: class free_space MB", lambda row: megabytes(row.get("pages_pool_class_free_space", 0)))
table("pool of the parent: class header MB", lambda row: megabytes(row.get("pages_pool_class_header", 0)))
table("pool of the parent: class old_field MB", lambda row: megabytes(row.get("pages_pool_class_old_field", 0)))
for words in ["words_pool_header_bits", "words_pool_old_object", "words_pool_new_in_free_cell", "words_pool_cell_used_again",
              "words_pool_object_freed", "words_pool_free_cells", "words_data_image", "words_bits_image", "words_image_header"]:
    table(words + " (thousand)", lambda row: row.get(words, 0) / 1000)
table("time s", lambda row: row.get("time_ns", 0) / 1e9, "{:9.2f}")
table("compile s", lambda row: row.get("compile_ms", 0) / 1e3, "{:9.2f}")
table("allocated MB", lambda row: row.get("allocated_bytes", 0) / 2**20)
table("collections", lambda row: row.get("collections", 0))
table("full collections", lambda row: row.get("full_collections", 0))
table("shared with the parent (Shared_Dirty) MB", lambda row: row.get("rollup_kb_Shared_Dirty", 0) / 1024)
table("resident MB", lambda row: row.get("rollup_kb_Rss", 0) / 1024)

print()
print("sums over the parts, MB (pages of the parent + new pages):")
for setting in settings:
    by_kind = "  ".join(f"{kind} {megabytes(total(setting, f'pages_copied_{kind}')):6.0f}+{megabytes(total(setting, f'pages_new_{kind}')):6.0f}"
                        for kind in KINDS)
    print(f"  {setting:24} alone {total(setting, 'rollup_kb_Private_Dirty') / 1024:8.0f} | {by_kind} | time {total(setting, 'time_ns') / 1e9:6.1f} s"
          f" compile {total(setting, 'compile_ms') / 1e3:6.1f} s allocated {total(setting, 'allocated_bytes') / 2**30:5.1f} GB")
    classes = "  ".join(f"{name} {megabytes(total(setting, 'pages_pool_class_' + name)):.0f}" for name in ("free_space", "header", "old_field"))
    print(f"  {'':24} pool pages of the parent: equal {megabytes(total(setting, 'pages_equal_pool')):.0f}  {classes}")

print()
print("the parents (memory of their own, kB, before and after they got the code):")
for row in rows:
    if row["part"] in PARENTS:
        facts = [f"{key} {row[key]}" for key in ("calls", "calls_resolved", "trace_ms", "prepare_ms", "prepare_compile_ms",
                                                   "edit_ms", "frozen_bytes", "frozen_total_bytes", "freeze_ms") if key in row]
        print(f"  {row['setting']:34} {row['part']:18} {row.get('before_Private_Dirty_kb', 0):9} -> {row.get('after_Private_Dirty_kb', 0):9}"
              f"  live {row.get('after_live_bytes', 0) >> 20} MB  " + ", ".join(facts))
traces = [row for row in rows if row["setting"] == "trace"]
if traces:
    print(f"  the traces: {len(traces)} parts, {sum(row.get('calls', 0) for row in traces)} calls (with repeats),"
          f" {sum(row.get('trace_ms', 0) for row in traces) / 1000:.1f} s")

print()
print("the parts that run no test:")
for row in rows:
    if row["part"] in SPECIAL:
        print(f"  {row['setting']:18} {row['part']:24} alone {row.get('rollup_kb_Private_Dirty', 0):7} kB  pool {row.get('pages_copied_pool', 0) * 4:6} kB"
              f" (equal {row.get('pages_equal_pool', 0) * 4}, free_space {row.get('pages_pool_class_free_space', 0) * 4},"
              f" header {row.get('pages_pool_class_header', 0) * 4}, old_field {row.get('pages_pool_class_old_field', 0) * 4})"
              f"  malloc {row.get('pages_copied_malloc', 0) * 4} kB  image {row.get('pages_copied_image', 0) * 4} kB  anon {row.get('pages_copied_anon', 0) * 4} kB")

if "--parts" in sys.argv:
    print()
    print(f"{'part':34} {'cold MB':>8} {'cold s':>7} {'alloc':>6} | {'warm MB: plain':>14} {'coll':>7} {'no full':>7} {'warm s':>7} {'alloc':>7} {'gc':>3} | pass cold, warm")
    cold = {row["part"]: row for row in rows if row["setting"] == "collected"}
    for part, row in sorted(cold.items(), key=lambda item: item[1].get("rollup_kb_Private_Dirty", 0)):
        if part in SPECIAL:
            continue
        w = [warm.get(("warm_" + setting, part), {}) for setting in ("plain", "collected", "collected_no_full")]
        print(f"{part[:34]:34} {row.get('rollup_kb_Private_Dirty', 0) / 1024:8.1f} {row.get('time_ns', 0) / 1e9:7.2f} {row.get('allocated_bytes', 0) / 2**20:6.0f} |"
              f" {w[0].get('rollup_kb_Private_Dirty', 0) / 1024:14.1f} {w[1].get('rollup_kb_Private_Dirty', 0) / 1024:7.1f} {w[2].get('rollup_kb_Private_Dirty', 0) / 1024:7.1f}"
              f" {w[1].get('time_ns', 0) / 1e9:7.2f} {w[1].get('allocated_bytes', 0) / 2**20:7.1f} {w[1].get('collections', 0):3} |"
              f" {row.get('pass', 0)}, {w[1].get('pass', 0)}")

if "--fields" in sys.argv:
    cold_fields = collections.defaultdict(collections.Counter)
    for line in (open(out + "/fields.tsv") if os.path.exists(out + "/fields.tsv") else []):
        setting, key, value = line.rstrip("\n").split("\t")
        cold_fields[setting][key] += int(value)
    for name, found in (("collected", cold_fields["collected"]), ("warm_collected", warm_fields["warm_collected"])):
        for in_image, title in ((True, "image objects"), (False, "pool objects")):
            items = [(key, value) for key, value in found.items()
                     if key.startswith("image: ") == in_image and not key.startswith("malloc")]
            print(f"\n{name}: words that changed in {title} of the parent: {sum(value for key, value in items)}")
            for key, value in sorted(items, key=lambda item: -item[1])[:28]:
                print(f"   {value:9}  {key}")

if "--malloc" in sys.argv:
    MALLOC_KINDS = ["size", "free_links", "free_body", "top", "big", "array", "other", "unknown"]
    print()
    print("the heap of malloc: the chunk of glibc that holds each word that a copy changed, as the twin has it")
    for setting in settings:
        found = [row for row in parts_of(setting) if row.get("malloc_heap_kb", 0) > 0]
        if not found:
            continue
        first = found[0]
        print(f"  {setting}: the heap {first['malloc_heap_kb'] / 1024:.0f} MB in {first['malloc_heap_chunks']} chunks;"
              f" free {first.get('parent_malloc_free_kb', 0) / 1024:.0f} MB in {first['malloc_heap_free_chunks']} chunks;"
              f" {first['malloc_heap_arrays']} arrays of the collector")
    for row in rows:
        if row["part"] in PARENTS and "before_heap_Private_Dirty_kb" in row:
            print(f"  {row['setting']:24} the parent: its own {row['before_Private_Dirty_kb'] / 1024:6.0f} -> {row['after_Private_Dirty_kb'] / 1024:6.0f} MB,"
                  f" its own in the heap {row['before_heap_Private_Dirty_kb'] / 1024:6.0f} -> {row['after_heap_Private_Dirty_kb'] / 1024:6.0f} MB,"
                  f" the heap {row['before_heap_Size_kb'] / 1024:6.0f} -> {row['after_heap_Size_kb'] / 1024:6.0f} MB")
    print(f"{'pages MB, by the kind with the most words':46}" + "".join(" | " + f"{setting:^29}" for setting in settings))
    for kind in MALLOC_KINDS:
        table(f"  {kind}", lambda row: megabytes(row.get(f"pages_malloc_kind_{kind}", 0)))
    print(f"{'words MB':46}")
    for kind in MALLOC_KINDS:
        table(f"  {kind}", lambda row: row.get(f"words_malloc_kind_{kind}", 0) * 8 / 2**20, "{:9.2f}")
    for setting in settings:
        items = sorted(((key, value) for key, value in warm_fields[setting].items() if key.startswith("malloc")), key=lambda item: -item[1])
        if items:
            print(f"\n{setting}: words that changed in the heap of malloc, by label (MB)")
            for key, value in items[:16]:
                print(f"   {value * 8 / 2**20:9.2f}  {key}")
