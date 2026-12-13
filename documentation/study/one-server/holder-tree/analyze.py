#!/usr/bin/env python3
"""The measures of runs of the probe H6, from the files that drive.py writes.

    python3 analyze.py RUN...     a table for each run, then one table of all runs

Each run has two phases. The setup goes from the start to the write of the changes: each worktree
gets ready at its point and runs the parts one time. The edit goes from the write of the changes
to the end: each worktree runs the parts again after its change.

The measures:

- time: from the start to the ready of each worktree; from the write of the changes to each part
  result and to the last one of each worktree;
- memory: the sum of Pss of all processes of the way at each sample, and its peak in each phase;
  the same for the processes of each worktree; the sum of the memory that the processes have
  alone (Private_Clean + Private_Dirty); and the peak of the control groups, which counts the
  page cache too;
- processor time: the usage of the control groups of the way, in each phase.

A process of the server way belongs to the holder of its nearest ancestor, by holders.json: a
compiler child and a part belong to the holder that forked them. A process of the stock way
belongs to the job of its worktree. 1 MB is 1,024 kB.
"""

import json
import statistics
import sys
from collections import defaultdict
from pathlib import Path


def read_words(line):
    facts = {}
    for word in line.rstrip("\n").split("\t"):
        key, _, value = word.partition("=")
        facts[key] = value
    return facts


def read_events(run):
    events = []
    for line in (run / "events.tsv").read_text().splitlines():
        words = line.split("\t")
        events.append((float(words[0]), words[1], read_words("\t".join(words[2:])) if len(words) > 2 else {}))
    return events


def read_parts(run):
    return [read_words(line) for line in (run / "parts.tsv").read_text().splitlines() if line]


def read_samples(run):
    lines = (run / "samples.tsv").read_text().splitlines()
    columns = lines[0].split("\t")
    rows = []
    for line in lines[1:]:
        row = dict(zip(columns, line.split("\t")))
        for key in row:
            if key not in ("group", "name"):
                row[key] = float(row[key])
        rows.append(row)
    return rows


def label_processes(run, samples):
    """The label of each pid: the worktree or the holder that it belongs to."""
    holders = run / "holders.json"
    if not holders.exists():
        return {int(row["pid"]): row["group"] for row in samples}
    named = {pid: name for name, pid in json.loads(holders.read_text()).items()}
    parent = {int(row["pid"]): int(row["ppid"]) for row in samples}
    labels = {}
    for pid in parent:
        walk = pid
        while walk in parent and walk not in named:
            walk = parent[walk]
        labels[pid] = named.get(walk, "driver")
    return labels


def mb(kb):
    return round(kb / 1024)


def summarize(run):
    events = read_events(run)
    parts = read_parts(run)
    samples = read_samples(run)
    labels = label_processes(run, samples)
    way = "server" if (run / "holders.json").exists() else "stock"
    edit = next(t for t, what, _ in events if what == "changes_written")
    end = next(t for t, what, _ in events if what == "end")
    summary = {"run": run.name, "way": way, "edit_s": round(edit / 1000, 1), "end_s": round(end / 1000, 1), "worktrees": {}}

    # time
    for t, what, facts in events:
        name = facts.get("worktree")
        if what in ("ready", "done") and name:
            entry = summary["worktrees"].setdefault(name, {})
            entry["ready_s" if what == "ready" else "edit_to_last_s"] = round((t if what == "ready" else t - edit) / 1000, 1)
        if what == "compiled" and facts.get("holder", "").startswith("W"):
            entry = summary["worktrees"].setdefault(facts["holder"], {})
            entry["compile_child_s"] = round(int(facts["child_ms"]) / 1000, 1)
            entry["stale"] = int(facts.get("stale_found", 0))
            entry["roots"] = int(facts["roots"]) if "roots" in facts else ""
            entry["exit_s"] = round((int(facts["child_ms"]) - int(facts.get("apply_ms", 0)) - int(facts.get("select_ms", 0))
                                     - int(facts.get("compile_again_ms", 0)) - int(facts.get("mark_ms", 0))
                                     - int(facts.get("stale_scan_ms", 0))) / 1000, 1)
            entry["compile_child_peak_mb"] = mb(int(facts["child_peak_kb"]))
    # the compiler children and the loads of the holders
    summary["holders"] = {}
    number = lambda facts, key: int(facts[key]) if key in facts else ""
    seconds = lambda facts, key: round(int(facts[key]) / 1000, 1) if key in facts else ""
    for t, what, facts in events:
        holder = facts.get("holder")
        if what == "compiled":
            entry = summary["holders"].setdefault(holder, {})
            entry.update({"child_s": seconds(facts, "child_ms"), "child_cpu_s": seconds(facts, "child_cpu_ms"),
                          "child_peak_mb": mb(int(facts["child_peak_kb"])), "marked": number(facts, "marked"),
                          "infer_s": seconds(facts, "infer_ms"), "infer_gc_s": seconds(facts, "infer_gc_ms"),
                          "lacking_before": number(facts, "lacking_before"),
                          "reached_parts": number(facts, "reached_parts"), "ended": number(facts, "ended"),
                          "ended_direct": number(facts, "ended_direct"), "ended_inlined": number(facts, "ended_inlined"),
                          "ended_names": number(facts, "ended_names"), "ended_names_instance": number(facts, "ended_names_instance"),
                          "ended_names_inlined": number(facts, "ended_names_inlined"),
                          "select_old_code": number(facts, "select_old_code")})
            entry.update({key: int(value) for key, value in facts.items() if key.startswith("cone_") or key.startswith("ended_needs")})
        if what == "loaded" and "load_us" in facts:
            entry = summary["holders"].setdefault(holder, {})
            entry.update({"load_ms": round(int(facts["load_us"]) / 1000), "file_code": number(facts, "file_code"),
                          "alone_mb": mb(int(facts["after_alone_kb"])), "stored": number(facts, "stored"),
                          "old_methods": number(facts, "old_methods"), "old_code": number(facts, "old_code"),
                          "old_note_ms": round(int(facts["old_note_us"]) / 1000) if "old_note_us" in facts else "",
                          "file_old_code": number(facts, "file_old_code")})
    for t, what, facts in events:
        if what in ("ready", "done") and facts.get("worktree") and "parts_ms" in facts:
            summary["worktrees"][facts["worktree"]]["parts_before_s" if what == "ready" else "parts_after_s"] = seconds(facts, "parts_ms")
    for name, entry in summary["worktrees"].items():
        after = [float(p["seen_ms"]) - edit for p in parts if p["worktree"] == name and p["phase"] == "after"]
        if after:
            entry["edit_to_first_s"] = round(min(after) / 1000, 1)
            entry["edit_to_median_s"] = round(statistics.median(after) / 1000, 1)
        entry["parts_after"] = len(after)
        entry["parts_failed"] = sum(1 for p in parts if p["worktree"] == name and p.get("result") != "done")
        # the count of old bodies (holder_tree.jl): the code of old method instances that a part made or compiled
        old = [int(p.get("old_code_new", 0)) + int(p.get("old_code_compiled", 0)) for p in parts if p["worktree"] == name]
        entry["old_bodies"] = sum(old)
        entry["old_bodies_parts"] = sum(1 for count in old if count > 0)
        entry["old_constants"] = sum(int(p.get("old_code_constant", 0)) for p in parts if p["worktree"] == name)
        entry["old_inferred"] = sum(int(p.get("old_code_inferred", 0)) for p in parts if p["worktree"] == name)
        entry["old_counted_parts"] = sum(1 for p in parts if p["worktree"] == name and "old_code_new" in p)

    # memory
    by_time = defaultdict(list)
    for row in samples:
        by_time[row["t_ms"]].append(row)
    phases = {"setup": (0, edit), "edit": (edit, end + 1)}
    memory = {}
    for phase, (low, high) in phases.items():
        peak_pss = peak_alone = 0
        peak_label = defaultdict(float)
        peak_label_alone = defaultdict(float)
        for t, rows in by_time.items():
            if not (low <= t < high):
                continue
            peak_pss = max(peak_pss, sum(r["Pss_kb"] for r in rows))
            peak_alone = max(peak_alone, sum(r["Private_Clean_kb"] + r["Private_Dirty_kb"] for r in rows))
            pss = defaultdict(float)
            alone = defaultdict(float)
            for r in rows:
                pss[labels[int(r["pid"])]] += r["Pss_kb"]
                alone[labels[int(r["pid"])]] += r["Private_Clean_kb"] + r["Private_Dirty_kb"]
            for label in pss:
                peak_label[label] = max(peak_label[label], pss[label])
                peak_label_alone[label] = max(peak_label_alone[label], alone[label])
        memory[phase] = {"peak_pss_mb": mb(peak_pss), "peak_alone_mb": mb(peak_alone),
                         "label_peak_pss_mb": {k: mb(v) for k, v in sorted(peak_label.items())},
                         "label_peak_alone_mb": {k: mb(v) for k, v in sorted(peak_label_alone.items())}}
    # at rest: the last sample before the write of the changes, when each worktree is ready and
    # no part runs, and the last sample before the end
    for name, moment in (("rest_ready", edit), ("rest_end", end)):
        times = [t for t in by_time if t < moment]
        rows = by_time[max(times)] if times else []
        pss = defaultdict(float)
        alone = defaultdict(float)
        for r in rows:
            pss[labels[int(r["pid"])]] += r["Pss_kb"]
            alone[labels[int(r["pid"])]] += r["Private_Clean_kb"] + r["Private_Dirty_kb"]
        memory[name] = {"pss_mb": mb(sum(pss.values())), "alone_mb": mb(sum(alone.values())),
                        "label_pss_mb": {k: mb(v) for k, v in sorted(pss.items())},
                        "label_alone_mb": {k: mb(v) for k, v in sorted(alone.items())}}
    summary["memory"] = memory

    # the control groups: processor time and peak
    groups = {}
    for t, what, facts in events:
        if what in ("changes_written", "end"):
            for key, value in facts.items():
                if way == "server":
                    groups.setdefault("server", {})[f"{what}_{key}"] = float(value)
                else:
                    name, _, measure = key.partition("_")
                    groups.setdefault(name, {})[f"{what}_{measure}"] = float(value)
    cpu_setup = sum(g.get("changes_written_cpu_s", 0) for g in groups.values())
    cpu_end = sum(g.get("end_cpu_s", 0) for g in groups.values())
    summary["cpu_setup_s"] = round(cpu_setup)
    summary["cpu_edit_s"] = round(cpu_end - cpu_setup)
    summary["group_peak_mb"] = {name: mb(g.get("end_memory_peak_kb", 0)) for name, g in groups.items()}
    summary["group_peak_sum_mb"] = sum(summary["group_peak_mb"].values())
    return summary


def print_run(s):
    print(f"## {s['run']} ({s['way']})\n")
    print(f"The changes were written at {s['edit_s']} s; the run ended at {s['end_s']} s.\n")
    print("| worktree | ready (s from start) | edit to first result (s) | edit to median result (s) | edit to last result (s) | compile child (s) | of it, the exit and the rest (s) | instances compiled or marked | calls of the records | compile child peak (MB) | parts after | not done |")
    print("| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |")
    for name, e in sorted(s["worktrees"].items()):
        print(f"| {name} | {e.get('ready_s', '')} | {e.get('edit_to_first_s', '')} | {e.get('edit_to_median_s', '')} | {e.get('edit_to_last_s', '')} "
              f"| {e.get('compile_child_s', '')} | {e.get('exit_s', '')} | {e.get('stale', '')} | {e.get('roots', '')} | {e.get('compile_child_peak_mb', '')} | {e['parts_after']} | {e['parts_failed']} |")
    print()
    if s.get("holders"):
        print("| holder | compiler child (s) | its processor time (s) | its peak (MB) | marked | of them, with no code before the change | inference (s) | of it, the collector (s) | reached parts | ended instances | of a changed method | with inlined code of one | that name one in their edges | of them, an instance of one | of them, with inlined code of one | load (ms) | code instances of the file | alone after the load (MB) | from the store |")
        print("| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |")
        for name, e in s["holders"].items():
            keys = ("child_s", "child_cpu_s", "child_peak_mb", "marked", "lacking_before", "infer_s", "infer_gc_s", "reached_parts", "ended", "ended_direct",
                    "ended_inlined", "ended_names", "ended_names_instance", "ended_names_inlined", "load_ms", "file_code", "alone_mb", "stored")
            print(f"| {name} | " + " | ".join(str(e.get(key, "")) for key in keys) + " |")
        print()
        if any("cone_instances" in e for e in s["holders"].values()):
            print("| holder | method instances of the cone | of changed methods | that name a changed method | that name code that the compiler can run | one of the two | "
                  "with the copies of the debug information | with a method as each instance | with the copies by stored source | "
                  "ended instances that need new code | by stored source |")
            print("| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |")
            for name, e in s["holders"].items():
                keys = ("cone_instances", "cone_changed", "cone_names_changed", "cone_names_foldable", "cone_first", "cone_needs",
                        "cone_needs_by_method", "cone_needs_by_source", "ended_needs", "ended_needs_by_source")
                print(f"| {name} | " + " | ".join(str(e.get(key, "")) for key in keys) + " |")
            print()
        if any("old_methods" in e and e["old_methods"] != "" for e in s["holders"].values()):
            print("The note of old code at each load, holder: old methods / noted code instances / time of the note (ms) / "
                  "code instances of old method instances that the load added / that the compiler child selected: "
                  + ", ".join(f"{name} {e.get('old_methods', '')} / {e.get('old_code', '')} / {e.get('old_note_ms', '')} / {e.get('file_old_code', '')} / {e.get('select_old_code', '')}"
                              for name, e in s["holders"].items()) + ".\n")
        print("The parts of each worktree, before / after its change (s): "
              + ", ".join(f"{name} {e.get('parts_before_s', '')} / {e.get('parts_after_s', '')}" for name, e in sorted(s["worktrees"].items())) + ".\n")
    if any(e.get("old_counted_parts") for e in s["worktrees"].values()):
        print("Old bodies that the parts made or compiled, worktree: count / parts with one / constant calls / inferred and not compiled / parts counted: "
              + ", ".join(f"{name} {e['old_bodies']} / {e['old_bodies_parts']} / {e['old_constants']} / {e['old_inferred']} / {e['old_counted_parts']}"
                          for name, e in sorted(s["worktrees"].items())) + ".\n")
    print("| phase | peak of the sum of Pss (MB) | peak of the sum alone (MB) | peak of Pss by label (MB) |")
    print("| --- | --- | --- | --- |")
    for phase, m in s["memory"].items():
        if phase.startswith("rest"):
            continue
        labels = ", ".join(f"{k} {v}" for k, v in m["label_peak_pss_mb"].items())
        print(f"| {phase} | {m['peak_pss_mb']} | {m['peak_alone_mb']} | {labels} |")
    print()
    for name, text in (("rest_ready", "when all are ready"), ("rest_end", "at the end")):
        m = s["memory"][name]
        labels = ", ".join(f"{k} {v} / {m['label_alone_mb'][k]}" for k, v in m["label_pss_mb"].items())
        print(f"At rest, {text}: the sum of Pss {m['pss_mb']} MB, alone {m['alone_mb']} MB; by label, Pss / alone (MB): {labels}.\n")
    print(f"Processor time: setup {s['cpu_setup_s']} s, edit {s['cpu_edit_s']} s. "
          f"Peak of the control groups: {s['group_peak_mb']} MB, sum {s['group_peak_sum_mb']} MB.\n")


def print_all(summaries):
    print("## All runs\n")
    print("| run | way | last ready (s) | edit to last result W0 / W1 / W2 (s) | peak Pss setup / edit (MB) | Pss at rest, all ready (MB) | processor time setup / edit (s) |")
    print("| --- | --- | --- | --- | --- | --- | --- |")
    for s in summaries:
        w = s["worktrees"]
        last = " / ".join(str(w.get(n, {}).get("edit_to_last_s", "")) for n in sorted(w))
        ready = max((e.get("ready_s", 0) for e in w.values()), default="")
        print(f"| {s['run']} | {s['way']} | {ready} | {last} | {s['memory']['setup']['peak_pss_mb']} / {s['memory']['edit']['peak_pss_mb']} "
              f"| {s['memory']['rest_ready']['pss_mb']} | {s['cpu_setup_s']} / {s['cpu_edit_s']} |")
    print()


def main(arguments):
    summaries = [summarize(Path(run)) for run in arguments]
    for s in summaries:
        print_run(s)
        (Path(arguments[summaries.index(s)]) / "summary.json").write_text(json.dumps(s, indent=1))
    print_all(summaries)


if __name__ == "__main__":
    main(sys.argv[1:])
