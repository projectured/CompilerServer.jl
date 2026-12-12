#!/usr/bin/env python3
"""The driver of the probe H6: three worktrees at three points of the history of the kernel of
projectured-julia, each with one change at the same time, in one of two ways.

    python3 drive.py stock CONFIG OUT     the cycle of today: a test session for each worktree
    python3 drive.py server CONFIG OUT    the tree of holders of holder_tree.jl

CONFIG is a JSON file (see config-kernel.json). Each `--set KEY=JSON` after OUT sets one key of
the config for this run. The two ways do the same work:

1. The setup: each worktree gets ready to test at its point, and runs the parts one time.
2. When the three worktrees are ready, the driver writes the change of each worktree into its
   files at one time. Then each worktree runs the parts again, at the same time as the others.

A change prefixes the first statement of the body of each named method with `nothing; `: the
method does the same work, and the runtime ends its code as for any edit. The driver writes the
files back at the end.

The server way has two more keys. With `store`, a folder, the file of changes of the root holder
and of each point stays there: a run loads the file of a holder when the store has it, and makes
the file and copies it there when the store does not. With `only_reached`, a worktree runs after
its change only the parts that its compiler child lists as reached (`reached.tsv`). With
`rest_seconds`, the driver waits that time between the ready of the last worktree and the write
of the changes, so that a sample shows the tree at rest.

`stock` runs outside a sandbox. It starts the session of each worktree as a job of bounded-run
(`tool/run-tests.jl --stay`, in `julia-worktree run`), and writes the request files of a session
itself, as `--send` writes them. `server` runs in the sandbox of `julia-worktree run`, in the job
that holds the tree, with the Julia of the branch fork-threads.

A sampler reads `/proc/PID/smaps_rollup` and `/proc/PID/stat` of each process of the way every
half second: the processes of the control group of each job of the way. OUT gets:

    samples.tsv     one row for each process at each sample
    processes.tsv   the command line of each process, when the sampler first saw it
    events.tsv      the events of the run, each with its time and its facts
    parts.tsv       one row for each run of a part
"""

import json
import os
import re
import socket
import subprocess
import sys
import threading
import time
from pathlib import Path

ROLLUP_KEYS = ("Rss", "Pss", "Private_Clean", "Private_Dirty", "Shared_Clean", "Shared_Dirty", "Anonymous", "Swap")
CLOCK_TICKS = os.sysconf("SC_CLK_TCK")


# ── the system ──────────────────────────────────────────────────────────────

def read_rollup(pid):
    try:
        text = Path(f"/proc/{pid}/smaps_rollup").read_text()
    except OSError:
        return None
    facts = {}
    for line in text.splitlines():
        words = line.split()
        if len(words) == 3 and words[2] == "kB":
            facts[words[0].rstrip(":")] = int(words[1])
    return facts if "Pss" in facts else None


def read_stat(pid):
    """The name, the parent and the processor ticks of a process, or None."""
    try:
        text = Path(f"/proc/{pid}/stat").read_text()
    except OSError:
        return None
    close = text.rindex(")")
    fields = text[close + 2:].split()
    return text[text.index("(") + 1:close], int(fields[1]), int(fields[11]) + int(fields[12])


def read_command(pid):
    try:
        return Path(f"/proc/{pid}/cmdline").read_bytes().replace(b"\0", b" ").decode(errors="replace").strip()
    except OSError:
        return ""


def cgroup_of(pid="self"):
    for line in Path(f"/proc/{pid}/cgroup").read_text().splitlines():
        if line.startswith("0::"):
            return Path("/sys/fs/cgroup") / line[3:].lstrip("/")
    raise RuntimeError("no control group")


def cgroup_pids(path):
    pids = []
    for folder, _folders, files in os.walk(path):
        if "cgroup.procs" in files:
            try:
                pids += [int(word) for word in Path(folder, "cgroup.procs").read_text().split()]
            except OSError:
                pass
    return pids


def cgroup_facts(path):
    """The processor seconds and the peak memory of a control group."""
    facts = {}
    try:
        for line in Path(path, "cpu.stat").read_text().splitlines():
            key, value = line.split()
            if key == "usage_usec":
                facts["cpu_s"] = round(int(value) / 1e6, 2)
        facts["memory_peak_kb"] = int(Path(path, "memory.peak").read_text().split()[0]) // 1024
        facts["memory_now_kb"] = int(Path(path, "memory.current").read_text().split()[0]) // 1024
    except OSError:
        pass
    return facts


def job_cgroup(name, seconds=120):
    """The control group of the job `name` of bounded-run, from its runtime file."""
    runtime = Path("/var/tmp/bounded-run", name, "runtime.json")
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        try:
            return Path("/sys/fs/cgroup") / json.loads(runtime.read_text())["cgroup"].lstrip("/")
        except (OSError, ValueError, KeyError):
            time.sleep(0.05)
    raise RuntimeError(f"the job {name} has no control group")


# ── the record ──────────────────────────────────────────────────────────────

class Record:
    """The rows of a run, with the time of each from the start of the run in milliseconds."""

    def __init__(self, out):
        self.start = time.monotonic_ns()
        self.lock = threading.Lock()
        self.events = open(out / "events.tsv", "w")
        self.parts = open(out / "parts.tsv", "w")

    def now(self):
        return round((time.monotonic_ns() - self.start) / 1e6, 1)

    def at(self, monotonic_ns):
        return round((monotonic_ns - self.start) / 1e6, 1)

    def event(self, what, **facts):
        line = "\t".join([str(self.now()), what] + [f"{key}={value}" for key, value in facts.items()])
        with self.lock:
            self.events.write(line + "\n")
            self.events.flush()
        print(line[:400], flush=True)

    def part(self, facts):
        with self.lock:
            self.parts.write("\t".join(f"{key}={value}" for key, value in facts.items()) + "\n")
            self.parts.flush()


class Sampler(threading.Thread):
    def __init__(self, out, record, find_groups, interval=0.5):
        super().__init__(daemon=True)
        self.record = record
        self.find_groups = find_groups
        self.interval = interval
        self.halt = threading.Event()
        self.rows = open(out / "samples.tsv", "w")
        self.rows.write("\t".join(["t_ms", "group", "pid", "ppid", "name", "ticks"] + [k + "_kb" for k in ROLLUP_KEYS]) + "\n")
        self.commands = open(out / "processes.tsv", "w")
        self.seen = set()

    def run(self):
        while not self.halt.is_set():
            t = self.record.now()
            for group, path in self.find_groups():
                for pid in cgroup_pids(path):
                    stat = read_stat(pid)
                    rollup = read_rollup(pid)
                    if stat is None or rollup is None:
                        continue
                    if pid not in self.seen:
                        self.seen.add(pid)
                        self.commands.write(f"{pid}\t{t}\t{group}\t{read_command(pid)}\n")
                    name, ppid, ticks = stat
                    self.rows.write("\t".join(map(str, [t, group, pid, ppid, name, ticks] + [rollup.get(k, 0) for k in ROLLUP_KEYS])) + "\n")
            self.rows.flush()
            self.commands.flush()
            self.halt.wait(self.interval)

    def stop(self):
        self.halt.set()
        self.join()


# ── the change ──────────────────────────────────────────────────────────────

def write_change(folder, places):
    """Prefix the line of each place with `nothing; `. Answers the texts of before, by file."""
    before = {}
    by_file = {}
    for path, line in places:
        by_file.setdefault(Path(folder, path), []).append(line)
    for file, lines in by_file.items():
        text = file.read_text()
        before[file] = text
        rows = text.split("\n")
        for line in lines:
            row = rows[line - 1]
            indent = len(row) - len(row.lstrip())
            rows[line - 1] = row[:indent] + "nothing; " + row[indent:]
        file.write_text("\n".join(rows))
    return before


def write_back(before):
    for file, text in before.items():
        file.write_text(text)


# ── the holders ─────────────────────────────────────────────────────────────

def ask(path, *words, seconds=3600):
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as connection:
        connection.settimeout(seconds)
        connection.connect(str(path))
        connection.sendall(("\t".join(map(str, words)) + "\n").encode())
        data = b""
        while not data.endswith(b"\n"):
            piece = connection.recv(65536)
            if not piece:
                break
            data += piece
    answer = {}
    for word in data.decode().strip().split("\t"):
        key, _, value = word.partition("=")
        answer[key] = value
    if answer.get("status") not in ("ok",):
        raise RuntimeError(f"{' '.join(map(str, words))}: {data.decode().strip()[:2000]}")
    return answer


def wait_for_socket(path, process, seconds=900):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        if process is not None and process.poll() is not None:
            raise RuntimeError(f"the holder ended with {process.returncode} before it listened at {path}")
        try:
            with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as connection:
                connection.connect(str(path))
                connection.sendall(b"memory\n")
                connection.recv(65536)
            return
        except OSError:
            time.sleep(0.05)
    raise RuntimeError(f"no holder at {path}")


def run_server(config, out):
    record = Record(out)
    group = cgroup_of()
    sampler = Sampler(out, record, lambda: [("server", group)])
    sampler.start()
    sockets = Path(config["sockets"], out.name)
    sockets.mkdir(parents=True, exist_ok=True)
    changes = out / "changes"
    parts_folder = out / "parts"
    parts_folder.mkdir(parents=True, exist_ok=True)
    socket_of = lambda name: sockets / name
    names = ["R"] + [point["name"] for point in config["points"]] + [w["name"] for w in config["worktrees"]]
    ready = {name: threading.Event() for name in names}
    holders = {}
    failures = []
    edited = threading.Event()
    befores = {}

    def write_all_changes():
        time.sleep(config.get("rest_seconds", 0))
        for w in config["worktrees"]:
            befores.update(write_change(w["folder"], w["change"]))
        record.event("changes_written", **cgroup_facts(group))
        edited.set()

    barrier = threading.Barrier(len(config["worktrees"]), action=write_all_changes)

    store = Path(config["store"]) if config.get("store") else None
    if store is not None:
        store.mkdir(parents=True, exist_ok=True)

    def find_stored(name):
        """The folder of the file of changes of the holder `name` in the store, or None."""
        return store / name if store is not None and (store / name / "Changes.ji").exists() else None

    def keep(name):
        if store is not None:
            subprocess.run(["cp", "-a", str(changes / name), str(store / name)], check=True)

    def read_reached(name):
        """The parts that the compiler child of the worktree `name` lists with a count above 0."""
        rows = [line.split("\t") for line in (changes / name / "reached.tsv").read_text().splitlines() if line]
        record.event("reached", worktree=name, parts=sum(1 for row in rows if int(row[1]) > 0),
                     **{row[0]: f"{row[1]}/{row[2]}" for row in rows})
        return [row[0] for row in rows if int(row[1]) > 0]

    def run_parts(name, phase, only=None):
        queue = [part for part in config["parts"] if only is None or part in only]
        running = {}
        started = time.monotonic_ns()
        while queue or running:
            while queue and len(running) < config["parts_at_a_time"]:
                part = queue.pop(0)
                result = parts_folder / f"{name}-{phase}-{part}.result"
                sent = time.monotonic_ns()
                answer = ask(socket_of(name), "run", part, result, parts_folder / f"{name}-{phase}-{part}.log")
                running[part] = (result, sent, answer["pid"])
            time.sleep(0.02)
            for part, (result, sent, pid) in list(running.items()):
                if result.exists():
                    seen = time.monotonic_ns()
                    facts = {"worktree": name, "phase": phase, "part": part, "sent_ms": record.at(sent), "seen_ms": record.at(seen)}
                    facts.update(word.partition("=")[::2] for word in result.read_text().strip().split("\t"))
                    record.part(facts)
                    del running[part]
                elif time.monotonic_ns() - sent > 900e9:
                    record.part({"worktree": name, "phase": phase, "part": part, "sent_ms": record.at(sent), "result": "timeout", "pid": pid})
                    del running[part]
        return (time.monotonic_ns() - started) / 1e6

    def make_point(point):
        try:
            ready[point["parent"]].wait()
            parent = socket_of(point["parent"])
            stored = find_stored(point["name"])
            if stored is None:
                answer = ask(parent, "compile", changes / point["name"], point["base"], point["folder"])
                record.event("compiled", holder=point["name"], **answer)
            answer = ask(parent, "holder", socket_of(point["name"]), point["name"])
            holders[point["name"]] = int(answer["pid"])
            record.event("forked", holder=point["name"], pid=answer["pid"])
            wait_for_socket(socket_of(point["name"]), None)
            answer = ask(socket_of(point["name"]), "load", stored or changes / point["name"])
            record.event("loaded", holder=point["name"], stored=int(stored is not None), **answer)
            stored is None and keep(point["name"])
            ready[point["name"]].set()
        except Exception as failure:
            failures.append(f"{point['name']}: {failure}")
            record.event("failed", holder=point["name"], reason=str(failure)[:1000])
            os._exit(1)

    def run_worktree(w):
        name = w["name"]
        try:
            ready[w["holder"]].wait()
            answer = ask(socket_of(w["holder"]), "holder", socket_of(name), name)
            holders[name] = int(answer["pid"])
            record.event("forked", holder=name, pid=answer["pid"])
            wait_for_socket(socket_of(name), None)
            ready[name].set()
            milliseconds = run_parts(name, "before")
            record.event("ready", worktree=name, parts_ms=round(milliseconds))
            barrier.wait()
            edited.wait()
            answer = ask(socket_of(name), "compile", changes / name, w["point_folder"], w["folder"])
            record.event("compiled", holder=name, **answer)
            answer = ask(socket_of(name), "load", changes / name)
            record.event("loaded", holder=name, **answer)
            reached = read_reached(name)
            milliseconds = run_parts(name, "after", reached if config.get("only_reached") else None)
            record.event("done", worktree=name, parts_ms=round(milliseconds), **cgroup_facts(group))
        except Exception as failure:
            failures.append(f"{name}: {failure}")
            record.event("failed", worktree=name, reason=str(failure)[:1000])
            barrier.abort()

    record.event("start", **cgroup_facts(group))
    log = open(out / "holders.log", "w")
    (out / "parts.txt").write_text("\n".join(config["parts"]) + "\n")
    options = ["--parts-file", str(out / "parts.txt")]
    for key in ("package", "suite", "warm"):
        if key in config:
            options += [f"--{key}", config[key]]
    root = subprocess.Popen([config["julia"], "--startup-file=no", "--threads=1", "--gcthreads=1,0", "--project=environment/all",
                             config["script"], "serve", str(socket_of("R"))] + options + config.get("serve_args", []),
                            stdout=log, stderr=subprocess.STDOUT)
    holders["R"] = root.pid
    record.event("forked", holder="R", pid=root.pid)
    # Daemon threads: when the start of R fails, a thread that waits for R does not hold the driver.
    threads = [threading.Thread(target=make_point, args=(point,), daemon=True) for point in config["points"]]
    threads += [threading.Thread(target=run_worktree, args=(w,), daemon=True) for w in config["worktrees"]]
    for thread in threads:
        thread.start()
    try:
        wait_for_socket(socket_of("R"), root)
        record.event("loaded", holder="R", **ask(socket_of("R"), "memory"))
        if "prepare_root" in config:
            # R holds no code of the parts: a compiler child of R marks the calls of the records,
            # and R loads its file.
            stored = find_stored("R")
            if stored is None:
                answer = ask(socket_of("R"), "compile", changes / "R", config["prepare_root"], config["prepare_root"])
                record.event("compiled", holder="R", **answer)
            record.event("loaded", holder="R", stored=int(stored is not None), **ask(socket_of("R"), "load", stored or changes / "R"))
            stored is None and keep("R")
        ready["R"].set()
        for thread in threads:
            thread.join()
    finally:
        write_back(befores)
        record.event("end", **cgroup_facts(group))
        for name in reversed(names):
            if name in holders:
                try:
                    ask(socket_of(name), "stop", seconds=10)
                except Exception:
                    pass
        root.wait(timeout=60)
        sampler.stop()
    (out / "holders.json").write_text(json.dumps(holders))
    if failures:
        print("failures:", *failures, sep="\n  ")
        return 1
    return 0


# ── the stock way ───────────────────────────────────────────────────────────

def send_request(record, session, words, name, phase):
    """Send a request to the session in `session`, as `--send` does, and wait for its end. Each part
    record that the session writes is a row of `parts.tsv`, with the time when it appeared."""
    requests = Path(session, "requests")
    results = Path(session, "results")
    requests.mkdir(parents=True, exist_ok=True)
    stem = f"{int(time.time() * 1000)}-{os.getpid()}-{name}-{phase}"
    hidden = requests / ("." + stem)
    hidden.write_text("\n".join(words) + "\n")
    sent = time.monotonic_ns()
    hidden.rename(requests / (stem + ".request"))
    done = results / (stem + ".done")
    table = results / (stem + ".tsv")
    columns = None
    taken = 0
    while True:
        finished = done.exists()
        if table.exists():
            lines = table.read_text().split("\n")
            if columns is None and lines and lines[0]:
                columns = lines[0].split("\t")
            complete = [line for line in lines[1:-1] if line]   # the last piece is a line not ended yet
            for line in complete[taken:]:
                facts = {"worktree": name, "phase": phase, "part": "", "sent_ms": record.at(sent), "seen_ms": record.now()}
                facts.update(zip(columns, line.split("\t")))
                record.part(facts)
            taken = len(complete)
        if finished:
            break
        time.sleep(0.02)
    code = done.read_text().strip()
    return code, (time.monotonic_ns() - sent) / 1e6


def run_stock(config, out):
    record = Record(out)
    run = out.name
    jobs = {w["name"]: f"h6-stock-{run}-{w['name'].lower()}" for w in config["worktrees"]}
    groups = {}
    sampler = Sampler(out, record, lambda: [(name, path) for name, path in list(groups.items())])
    sampler.start()
    environment = {key: value for key, value in os.environ.items()
                   if key not in ("CLAUDE_CODE_SESSION_ID", "JULIA_WORKTREE_JULIA", "JULIA_LOAD_PATH", "JULIA_DEPOT_PATH")}
    only = "r\"^(" + "|".join(re.sub(r"([\\^$.|?*+()\[\]{}])", r"\\\1", part) for part in config["parts"]) + ")$\""
    request = ["--only", only, config.get("package", "ProjecturedKernelTest"), config.get("suite", "test_kernel")]
    befores = {}
    edited = threading.Event()
    failures = []
    session_of = lambda w: Path(config["sessions"], run, w["name"])
    # A session stores the record of each run of a commit with no change in the store of the
    # records, and reads the records of main there for the memory of its workers. The sessions
    # read a copy of the store and write to it, so the store of the user stays as it is.
    records = out / "records"
    subprocess.run(["cp", "-a", str(Path.home() / ".cache" / "projectured-test-records"), str(records)], check=True)

    def write_all_changes():
        for w in config["worktrees"]:
            befores.update(write_change(w["folder"], w["change"]))
        record.event("changes_written", **{f"{name}_{key}": value for name, path in groups.items() for key, value in cgroup_facts(path).items()})
        edited.set()

    barrier = threading.Barrier(len(config["worktrees"]), action=write_all_changes)

    def run_worktree(w):
        name = w["name"]
        try:
            code, milliseconds = send_request(record, session_of(w), request, name, "before")
            record.event("ready", worktree=name, code=code, request_ms=round(milliseconds), **cgroup_facts(groups[name]))
            barrier.wait()
            edited.wait()
            code, milliseconds = send_request(record, session_of(w), request, name, "after")
            record.event("done", worktree=name, code=code, request_ms=round(milliseconds), **cgroup_facts(groups[name]))
        except Exception as failure:
            failures.append(f"{name}: {failure}")
            record.event("failed", worktree=name, reason=str(failure)[:1000])
            barrier.abort()

    record.event("start")
    for w in config["worktrees"]:
        session = session_of(w)
        if session.exists():
            raise RuntimeError(f"the session folder {session} exists: give each run a new one")
        command = [config["bounded_run"], "start", jobs[w["name"]], "--memory", config["job_memory"], "--cores", str(config["job_cores"]),
                   "--time", "1h", "--note", f"probe H6, run {run}: the test session of the worktree {w['name']}, the stock way", "--",
                   "env", f"PROJECTURED_TEST_RECORDS={records}",
                   config["julia_worktree"], "run", w["folder"], "--", "julia", "--startup-file=no", "--project=environment/all",
                   "tool/run-tests.jl", "--stay", str(session), "--workers", "auto", "--threads", "2", "--memory-from", "auto"]
        subprocess.run(command, cwd=w["folder"], env=environment, check=True, stdout=subprocess.DEVNULL)
        record.event("started", worktree=w["name"], job=jobs[w["name"]])
    for w in config["worktrees"]:
        groups[w["name"]] = job_cgroup(jobs[w["name"]])
    threads = [threading.Thread(target=run_worktree, args=(w,)) for w in config["worktrees"]]
    for thread in threads:
        thread.start()
    try:
        for thread in threads:
            thread.join()
    finally:
        write_back(befores)
        record.event("end", **{f"{name}_{key}": value for name, path in groups.items() for key, value in cgroup_facts(path).items()})
        for w in config["worktrees"]:
            try:
                send_request(record, session_of(w), ["--stop"], w["name"], "stop")
            except Exception:
                pass
        for w in config["worktrees"]:
            subprocess.run([config["bounded_run"], "watch", jobs[w["name"]], "--timeout", "120"], stdout=subprocess.DEVNULL)
        sampler.stop()
    (out / "jobs.json").write_text(json.dumps(jobs))
    if failures:
        print("failures:", *failures, sep="\n  ")
        return 1
    return 0


def main(arguments):
    way, config_path, out = arguments[0], Path(arguments[1]), Path(arguments[2])
    config = json.loads(config_path.read_text())
    for at, word in enumerate(arguments):
        if word == "--set":
            key, _, value = arguments[at + 1].partition("=")
            config[key] = json.loads(value)
    out.mkdir(parents=True, exist_ok=False)
    (out / "config.json").write_text(json.dumps(config, indent=1))
    if way == "stock":
        return run_stock(config, out)
    if way == "server":
        return run_server(config, out)
    raise SystemExit(f"the way {way} is not known")


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
