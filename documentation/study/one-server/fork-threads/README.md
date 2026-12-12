# A fork that starts threads

The probe H4 of the plan `the-probes-show-whether-a-tree-of-holders-holds.md`, of 2026-12-12.

## The question

In the tree of holders, a holder has one thread, because only the thread that calls `fork` is
in the copy. A test part and an application are forks of a holder, and they need threads: a
test worker of today runs with `--threads=2`. Can a fork of a process with one thread start
threads that run tasks, and what does that cost?

## The answer

It works, with a change of Julia of 212 lines in 8 files.

- **A fork starts its threads in 0.2 ms.** That is the median time of the call that starts 2 or
  4 threads of the default pool and 1 interactive thread. For 8 + 1 threads it is 0.3 ms.
- **A fork needs 0.1 to 0.3 ms more to become a process of its own.** It gets its own files for
  the event loop, a signal listener, its own file for the code of the compiler, and new random
  states.
- **1,000 of 1,000 forks pass, one at a time, and 1,000 of 1,000 pass, 8 at a time.** Each fork
  starts 4 + 1 threads and runs 16 tasks from `Threads.@spawn` on its 4 threads, and then one
  collection. One fork takes 22.3 ms from the `fork` call to its end.
- **Each of the 90 parts of the kernel suite of projectured-julia passes in a fork with 2 + 1
  threads**: 5,607 checks pass, 0 fail, 0 give an error. The 7 parts that use threads pass in 5
  of 5 forks each.
- **The threads cost 1.0 to 2.3 MB.** A fork with no new thread has 0.2 MB alone after its
  start. With 2 + 1 threads it has 1.2 MB alone, with 4 + 1 threads 1.6 MB, and with 8 + 1
  threads 2.5 MB.
- **The holder stays as it was.** After 2,210 forks it has one thread, it runs the workload, it
  compiles a new function, and its event loop works.

Each fork needs the four steps. Without them, a fork does not end at a stop signal, two forks
get the same random numbers, and 30 of 40 forks that use the event loop at the same time fail.

## The change of Julia

The branch `fork-threads` of our Julia, on the branch `gc-freeze`. It is local: nothing is
pushed. Linux only. The static analysis of Julia passes for the five files with code
(`threading`, `jl_uv`, `signal-handling`, `cgmemmgr`, `codegen-stubs`).

| Function | File | What it does |
| --- | --- | --- |
| `jl_reinit_forked_child()` | `src/threading.c` | The first call in the child. It calls the three functions below, and it gives the runtime and the main task new random states. It answers -1 when the parent had more than one thread. |
| `jl_io_loop_fork()` | `src/jl_uv.c` | The event loop of the child gets its own poll file, wake file and signal pipe. Each watcher goes into the new poll file. |
| `jl_restart_signal_listener()` | `src/signals-unix.c` | The child gets a signal listener thread, with its own event files and lock. |
| `jl_jit_reinit_forked_child()` | `src/cgmemmgr.cpp` | The file through which the compiler writes machine code is that of the child, and not that of the parent. |
| `jl_start_more_threads(ndefault, ninteractive)` | `src/threading.c` | A process with one thread gets the threads of the option `--threads=ndefault,ninteractive`, with the stock thread function of Julia. It returns when each new thread runs. |

The Julia part of the runtime needs no change. It reads the counts of the threads at each use.

## The method

The script `fork_threads.jl` is a holder: a Julia process with `--threads=1 --gcthreads=1,0`.
It runs each piece of work one time, so the code is compiled. It calls `jl_gc_freeze`. Then it
makes each child with `fork`. A child calls `jl_reinit_forked_child`, then
`jl_start_more_threads`, and then it does one piece of work. It writes its times into a pipe,
and it ends with `_exit`. The holder reads the pipe and waits for the end of the child. The
variant `without` calls only `jl_jit_reinit_forked_child`, so that the child can not damage the
holder.

The job of the holder has 6 cores. Each time is in microseconds, from `time_ns`.

The pieces of work:

| Check | The work of the child |
| --- | --- |
| `alone` | It reads the memory that it has alone, from `/proc/self/smaps_rollup`. |
| `each_thread` | One task for each thread of the default pool, pinned to that thread. The check of the counts: `Threads.nthreads()`, `Threads.maxthreadid()`, the pool of the main task. |
| `workload` | 16 tasks from `Threads.@spawn`. Each task fills and sorts an array of 200,000 numbers. Then one collection. |
| `collect` | The workload, 200 arrays from tasks on the other threads, and a full collection. |
| `compile` | A new function by `eval`, and 32 new specializations that the threads compile at the same time. |
| `loop` | A sleep, a timer, a process and its exit, the output of a process through a pipe, and 200 tasks on other threads that each sleep. |
| `signal` | It sleeps. The holder sends SIGTERM after 0.2 s. |
| `random` | A random number of the task, one of the runtime, and the name of a temporary file. |
| `exit` | The workload, and then `exit(7)` in place of `_exit`. |

For the test parts, the holder of the probe H3 (`../client-fork/holder.jl`) has a new option
`--threads N,M`. Its fork calls the two functions, and then it runs the part. The holder holds
the test package `ProjecturedKernelTest`. The client runs in the environment of the worktree,
as a usual test run does.

## The time to start the threads

The median of 20 children for each row. The fork call is the time of `fork` in the holder. The
total is the time from the `fork` call to the end of the child, as the holder sees it.

| The threads of the child | fork call | `jl_reinit_forked_child` | `jl_start_more_threads` | total |
| --- | --- | --- | --- | --- |
| 2 default + 1 interactive | 988 µs | 96 µs | 151 µs | 2,480 µs |
| 4 default + 1 interactive | 1,023 µs | 90 µs | 175 µs | 1,485 µs |
| 8 default + 1 interactive | 1,006 µs | 98 µs | 285 µs | 1,784 µs |

The largest time of `jl_start_more_threads` in the 20 children is 188, 232 and 1,253 µs. The
last row has 9 threads on 6 cores. In each of the 60 children, each thread of the default pool
ran its task, and the counts were right.

## 1,000 forks with a workload

Each child has 4 threads of the default pool and 1 interactive thread. The median of 1,000
children for each row.

| The series | ok | fork call | `jl_reinit_forked_child` | `jl_start_more_threads` | the workload | total | total, 90 % | total, most |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| one child at a time | 1,000 of 1,000 | 4,203 µs | 199 µs | 187 µs | 17,592 µs | 22,350 µs | 25,048 µs | 34,932 µs |
| 8 children at a time | 1,000 of 1,000 | 1,249 µs | 160 µs | 751 µs | 51,924 µs | 67,706 µs | 73,423 µs | 81,432 µs |

In each child, the 16 tasks ran on 4 different threads. The second series has 40 threads on 6
cores.

The same workload at other places:

| Where the workload runs | The time of one run |
| --- | --- |
| in the holder, with its one thread, with no fork (5 runs) | 27,090 µs |
| in a usual process with `--threads=4,1` (the median of 1,000 runs in one process) | 10,909 µs |
| in a child, the first run (the median of 1,000 children) | 17,592 µs |
| in a child, the second run (the median of 20 children) | 12,521 µs |

So the first run in a child takes 5 to 7 ms more than a later run. The first run takes new
memory for each array, and each thread runs for the first time. A usual process pays the same
in its first run, and the probe did not measure that.

## What a child needs of its own

| Check | With `jl_reinit_forked_child` | Without |
| --- | --- | --- |
| `signal`: the child ends at SIGTERM | 3 of 3. The child ends by the signal, 0.15 s after it. | 0 of 3. The child does not end in 3 s. |
| `random`: two children get different values | Yes: the task, the runtime and the file name differ. | No: the three values are equal in the two children. |
| `loop`, one child | 5 of 5 | not run |
| `loop`, 8 children at a time | 40 of 40 | 10 of 40. 29 children stop at an assertion of libuv, `uv__io_poll: Assertion '(unsigned) fd < loop->nwatchers' failed`. 1 child hangs until its alarm of 30 s. |

The other checks ran with the call only: `collect` 5 of 5, `compile` 5 of 5, and `exit` 5 of 5
with the exit code 7 at the holder.

In four earlier runs of the probe, 6, 7, 9 and 10 of 40 children passed the check `loop`
without the call.

## The memory of the threads

The memory that a child has alone, right after the start of its threads and before its work.
The median of 5 children. 1 MB is 1,024 kB.

| The threads of the child | alone |
| --- | --- |
| the one thread of the fork, no new thread | 224 kB |
| 2 default + 1 interactive | 1,240 kB |
| 4 default + 1 interactive | 1,676 kB |
| 8 default + 1 interactive | 2,568 kB |

## The test parts of projectured-julia

A usual test worker with `--threads=2` has 2 threads of the default pool, 1 interactive thread
and 2 threads of the collector. So the fork starts 2 + 1 threads.

| The run | The result |
| --- | --- |
| each of the 90 parts of `test_kernel`, one time | 90 of 90 parts pass: 5,607 checks pass, 0 fail, 0 give an error, 5 are marked broken. The sum of the times of the 90 clients is 80.1 s. |
| 7 parts that use threads, 5 times each | 35 of 35 pass: `test_editor_held_frames`, `test_kernel_frame_guards`, `test_agent_connection_event`, `test_editor_timer`, `test_build_editor`, `test_editor_fault_barriers`, `test_editor_inbox`. |
| the 3 parts of the probe H3, 5 times each | 15 of 15 pass. |

`test_editor_timer` passes its 28 checks in each of 5 forks. The fork compiles nothing for this
part. So this run does not show the cause of the exception that the copy-writes study saw in a
copy that compiles the part.

Two facts of the first tries:

- **The pools of the fork must be those of a usual worker.** A first form of the change added
  only threads of the default pool. With 2 threads of the default pool and no interactive
  thread, `test_editor_held_frames` failed 1 of its 56 checks in 5 of 5 forks: a code unit
  waited 3.05 s behind a task of the default pool, and the limit is 1.5 s. So
  `jl_start_more_threads` takes the counts of the two pools.
- **The client must have the environment of the worktree.** A fork takes the environment of
  the client. The part `test_supervised_runs` starts Julia processes of its own. With a client
  that had no load path of the worktree, the job of the client reached 4.9 GB, and the part did
  not end in 120 s. With the environment of the worktree, the part passes in 42.8 s.

## The facts that the probe found

1. **libuv of Julia has no `uv_loop_fork`.** The library is the branch `julia-uv2-1.48.0`.
   `jl_io_loop_fork` does the same work with two internal functions of libuv,
   `uv__platform_loop_delete` and `uv__platform_loop_init`. It puts each new file at the
   descriptor of the old file, so each watcher of the loop stays valid.
2. **A child does not handle a stop signal without a signal listener.** Julia blocks SIGINT and
   SIGTERM in each thread, and a listener thread waits for them. That thread is not in the
   child.
3. **A stop signal can come at a bad moment.** In the first try, the holder sent SIGTERM at once
   after the first output of the child. The child printed its stack, and it did not end in 3 s,
   in 3 of 3 children. With a wait of 0.2 s, the child ends. A comment in `signals-unix.c` names
   this case: the exit can stop when the signal comes at a bad place of the main thread. The
   probe did not examine whether a usual process does the same.
4. **The standard stream of a fork must have a copy of its descriptor.** The holder of the
   probe H3 gave the fork a stream on descriptor 1 itself. The part `test_suite_runner` has a
   block `redirect_stdout(devnull) do`. The end of the block could not put the file back, and
   the rest of the output was lost. Julia gives its standard streams a copy of the descriptor
   at its start. The holder does the same now.
5. **The time of the `fork` call differs between the series.** The median of a series is
   between 1.0 and 4.3 ms. The two series of 1,000 children do the same work, and their medians
   are 4.2 and 1.2 ms. The cause was not examined.
6. **The `exit` of a child takes 0.1 s.** A child that ends with `exit(7)` ends 127 ms after the
   `fork` call. A child with the same work that ends with `_exit` ends after 22 ms. The cause was
   not examined.

## The limits of the change

- The parent must have one thread and no thread of the collector: `--threads=1 --gcthreads=1,0`.
- A child has no thread of the collector, so a collection in a child runs on one thread. A
  usual worker with `--threads=2` has 2 such threads.
- A watch of a file change of the parent does not work in the child.
  `jl_reinit_forked_child` reports it in its answer.
- Linux only.

## Not examined

- A child that ends with `exit` runs the exit hooks that the holder registered. A hook that
  removes the temporary files of the holder would then run in the child.
- The worker threads of libuv, for a name lookup and for a file request with a callback. libuv
  of Julia does not start them again after a fork. The holder of the probe did not use them.
- A process handle of the parent in the child. The child can not wait for a process of its
  parent.
- The profiler and its timer in a child.
- A holder that loaded a library with threads of its own.
- The memory of a child after its work, and the time of a part against a usual worker.
- A platform other than Linux.

## How to run

```bash
J=<the Julia of the branch fork-threads>/usr/bin/julia

# the forks: a holder with one thread, in a job of bounded-run
$J --startup-file=no --threads=1 --gcthreads=1,0 fork_threads.jl forks.tsv --forks 1000 --threads 4 --interactive 1

# the same workload in a usual process
$J --startup-file=no --threads=4,1 --gcthreads=1,0 fork_threads.jl plain.tsv --plain --forks 1000

# the test parts: the holder of the probe H3 with threads in each fork, in a worktree of
# projectured-julia; then the measure in a second job, in the same environment
julia --startup-file=no --threads=1 --gcthreads=1,0 --project=environment/all \
    ../client-fork/holder.jl SOCKET ProjecturedKernelTest test_kernel --warm test_inversion --threads 2,1
../client-fork/client SOCKET list > names.txt
python3 ../client-fork/measure.py ../client-fork/client SOCKET all.tsv 1 $(cat names.txt)
```

## The files

| File | What it is |
| --- | --- |
| `fork_threads.jl` | the probe of the forks |
| `record/forks-4-1.tsv` | one row for each of the 2,210 children of the run |
| `record/plain-4-1.tsv` | the 1,000 runs of the workload in a usual process |
| `record/all-2-1.tsv` | each of the 90 parts of the kernel suite, one time, in a fork with 2 + 1 threads |
| `record/parts-2-1.tsv` | 10 parts, 5 times each, in a fork with 2 + 1 threads |
| `record/parts-2-0.tsv` | 7 parts, 5 times each, in a fork with 2 threads of the default pool and no interactive thread: the run where `test_editor_held_frames` fails |
| `record/summary.txt` | the result lines of the runs |
