#!/usr/bin/env python3
"""Measure a client that asks a holder for a fork that belongs to the client.

    measure.py CLIENT SOCKET OUT.tsv COUNT PART...

Each client (`client.c`) gets a new terminal as its three standard files, and this program reads
the other end of the terminal. For each client it writes one row into OUT.tsv:

    kind  name  run  first_ms  closed_ms  exit_code  bytes  ok

`first_ms` is the time from the start of the client to the first byte on the terminal, and
`closed_ms` the time until no process holds the terminal. `ok` is 1 when the check of the kind
holds:

    show   the fork got the terminal, the folder, the arguments, the environment, the control
           group, the cores and the score for the out-of-memory killer of the client;
    exit   the exit code of the client is the exit code that the request asked for;
    part   the part passed, and the exit code is 0 (COUNT clients for each PART).

Run this program as a job of `bounded-run`, so that the control group of the client is that of
the job.
"""

import os
import pty
import re
import select
import statistics
import subprocess
import sys
import time


def read_own(path, pattern):
    """The first group of `pattern` in the file of this process at `path`."""
    with open(path) as file:
        found = re.search(pattern, file.read(), re.MULTILINE)
    return found.group(1) if found else ""


def run_client(client, socket, arguments, mark):
    """Run one client at a new terminal. Give its output, its two times in ms, its exit code
    and the name of its terminal."""
    master, slave = pty.openpty()
    terminal = os.ttyname(slave)
    environment = dict(os.environ, CLIENT_FORK_MARK=mark)
    started = time.perf_counter_ns()
    process = subprocess.Popen([client, socket, *arguments], stdin=slave, stdout=slave,
                               stderr=slave, env=environment)
    os.close(slave)
    output = b""
    first = None
    while True:
        ready, _, _ = select.select([master], [], [], 120)
        if not ready:
            process.kill()
            break
        try:
            data = os.read(master, 65536)
        except OSError:
            break   # no process holds the terminal
        if not data:
            break
        if first is None:
            first = time.perf_counter_ns()
        output += data
    closed = time.perf_counter_ns()
    code = process.wait()
    os.close(master)
    first_ms = -1.0 if first is None else (first - started) / 1e6
    return output.decode(errors="replace").replace("\r\n", "\n"), first_ms, (closed - started) / 1e6, code, terminal


def check_show(output, terminal, arguments, mark):
    """The facts of the fork that are not those of the client, as a list of texts."""
    facts = dict(line.split("=", 1) for line in output.splitlines() if "=" in line)
    expected = {
        "terminal0": f"1 {terminal}", "terminal1": f"1 {terminal}", "terminal2": f"1 {terminal}",
        "folder": os.getcwd(), "arguments": " ".join(arguments), "mark": mark,
        "environment": str(len(os.environ) + (0 if "CLIENT_FORK_MARK" in os.environ else 1)),
        "cgroup": read_own("/proc/self/cgroup", r"^0::(.*)$"),
        "cores": read_own("/proc/self/status", r"^Cpus_allowed_list:\s*(\S+)"),
        "oom_score": read_own("/proc/self/oom_score_adj", r"^(\S+)"),
    }
    return [f"{key}: the fork has {facts.get(key)!r}, the client has {value!r}"
            for key, value in expected.items() if facts.get(key) != value]


def main():
    client, socket, out, count = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4])
    parts = sys.argv[5:]
    rows = []

    def record(kind, name, run, result, ok):
        output, first_ms, closed_ms, code, _terminal = result
        rows.append((kind, name, run, first_ms, closed_ms, code, len(output), int(ok)))
        print(f"{kind:6} {name:28} run {run:2}  first {first_ms:8.1f} ms  closed {closed_ms:8.1f} ms  "
              f"exit {code:3}  {'ok' if ok else 'NOT OK'}", flush=True)

    for run in range(1, count + 1):
        arguments = ["show", "one more", "argument"]
        mark = f"mark-{os.getpid()}-{run}"
        result = run_client(client, socket, arguments, mark)
        faults = check_show(result[0], result[4], arguments, mark)
        for fault in faults:
            print("  " + fault)
        if run == 1:
            print("".join("  | " + line + "\n" for line in result[0].splitlines()), end="")
        record("show", "show", run, result, not faults and result[3] == 0)
    for code in (0, 7, 41):
        result = run_client(client, socket, ["exit", str(code)], "")
        record("exit", f"exit {code}", 1, result, result[3] == code)
    for part in parts:
        for run in range(1, count + 1):
            result = run_client(client, socket, ["part", part], "")
            passed = re.search(r": \d+ pass, 0 fail, 0 error", result[0]) is not None
            if run == 1:
                print("".join("  | " + line + "\n" for line in result[0].splitlines()[-3:]), end="")
            record("part", part, run, result, passed and result[3] == 0)

    with open(out, "w") as file:
        file.write("kind\tname\trun\tfirst_ms\tclosed_ms\texit_code\tbytes\tok\n")
        for row in rows:
            file.write("\t".join(f"{value:.2f}" if isinstance(value, float) else str(value) for value in row) + "\n")
    print()
    for name in dict.fromkeys(row[1] for row in rows):
        mine = [row for row in rows if row[1] == name]
        print(f"{name:28} {len(mine):3} runs  first: median {statistics.median(row[3] for row in mine):8.1f} ms  "
              f"closed: median {statistics.median(row[4] for row in mine):8.1f} ms, "
              f"least {min(row[4] for row in mine):8.1f}, most {max(row[4] for row in mine):8.1f}  "
              f"ok {sum(row[7] for row in mine)} of {len(mine)}")
    return 0 if all(row[7] for row in rows) else 1


if __name__ == "__main__":
    sys.exit(main())
