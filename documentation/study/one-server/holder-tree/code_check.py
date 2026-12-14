"""The compare of step F4 of the plan `a-workload-step-waits-only-for-what-the-window-declares.md`
of projectured-julia: each line of the stable list of before (the lines of both lists of before)
must be in a list of after, except the lines that name the two changed functions or their
closures.

    python3 code_check.py FOLDER

FOLDER holds `before-1.txt`, `before-2.txt`, `after-1.txt` and `after-2.txt`, the lists of
`--trace-compile` of `code_check.jl`, or each of them compressed (`.txt.gz`). The script
writes `missing.txt` and `only-after.txt` into FOLDER and prints the counts.
"""

import gzip
import pathlib
import sys

CHANGED = ("_wait_for_quiet_window", "run_application_workload", "_set_lowest_pointer_limits!")


def read_list(path):
    # A list of a record is compressed: `before-1.txt.gz`.
    packed = pathlib.Path(str(path) + ".gz")
    opened = gzip.open(packed, "rt") if packed.exists() else open(path)
    with opened as lines:
        return {line.rstrip("\n") for line in lines if line.startswith("precompile(")}


def main():
    folder = pathlib.Path(sys.argv[1])
    before = [read_list(folder / f"before-{n}.txt") for n in (1, 2)]
    after = [read_list(folder / f"after-{n}.txt") for n in (1, 2)]
    stable = before[0] & before[1]
    either_after = after[0] | after[1]
    missing = sorted(line for line in stable - either_after if not any(name in line for name in CHANGED))
    missing_changed = sorted(line for line in stable - either_after if any(name in line for name in CHANGED))
    only_after = sorted(either_after - (before[0] | before[1]))
    (folder / "missing.txt").write_text("".join(line + "\n" for line in missing))
    (folder / "only-after.txt").write_text("".join(line + "\n" for line in only_after))
    print(f"before: {len(before[0])} and {len(before[1])} lines, stable {len(stable)}")
    print(f"after: {len(after[0])} and {len(after[1])} lines, in either {len(either_after)}")
    print(f"stable lines of before that no list of after holds: {len(missing)}, "
          f"and {len(missing_changed)} that name a changed function")
    print(f"lines of after that no list of before holds: {len(only_after)}")
    for line in missing[:40]:
        print("  missing:", line[:300])


if __name__ == "__main__":
    main()
