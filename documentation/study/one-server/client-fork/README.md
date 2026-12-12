# A fork that belongs to the process that asked

The probe H3 of the plan `the-probes-show-whether-a-tree-of-holders-holds.md`, of 2026-12-11.

## The question

In the tree of holders, a test part and an application are forks of a holder. A person or an
agent starts them from a terminal, in a job with a memory limit. So the fork must run as if the
process that asked had started it: with the terminal of that process, its folder, its arguments,
its environment and its limits. Does that work with no change of Julia, and what does it cost?

## The answer

It works with no change of Julia.

- **The fork gets all that the client sent.** In 40 of 40 runs, the fork had the terminal of
  the client as its three standard files, its folder, its arguments, its environment, its
  control group, its cores, and its score for the out-of-memory killer.
- **The exit code arrives.** The client exits with the exit code of the fork: 0, 7 and 41 in
  the check, and 137 for a fork that the kernel stopped.
- **The limits of the client hold for the fork, and not for the holder.** A client in a job
  with a cap of 1 GB asked for a fork that takes 3 GB. The kernel stopped the fork at 1 GB. The
  job of the client records one out-of-memory kill and the exit code 137. The holder stayed
  at 313 MB in its own job, and it served the next request.
- **The mechanism takes 3.5 ms.** That is the time from the start of the client to the end of
  a fork that only exits. The `fork` call in the holder takes 1.3 to 7.5 ms, with a median of
  3.0 and 4.0 ms in the two runs.
- **A small test part gives its result 37 ms after the start of the client**, when the holder
  has the code for the output of a fork. With no such code, the fork compiles it, and the same
  part needs 150 ms.

## The method

Three small programs:

| File | What it is |
|---|---|
| `holder.jl` | the holder: a Julia process with one thread that loads the kernel test package with the recorded calls in its image, then waits at a socket for one client at a time |
| `client.c` | the client: it sends its three standard files and its facts to the holder, waits, and exits with the code that the holder answers |
| `measure.py` | the measure: it starts each client at a new terminal, reads the other end of the terminal, and checks what the fork printed |

The client sends over a socket of the file system:

- its three standard files, as open files (`SCM_RIGHTS`);
- the control group of its process, from `/proc/self/cgroup`;
- its set of cores, and its score for the out-of-memory killer;
- its folder, its arguments and its environment.

The holder makes a copy of itself by `fork`. The copy:

1. opens its own memory in the place of the file through which the compiler of Julia writes
   machine code;
2. writes its process number into `cgroup.procs` of the control group of the client;
3. puts the three files of the client in the place of its standard files (`dup2`);
4. takes the cores, the score, the folder, the environment and the arguments;
5. makes new standard streams of Julia of the type `IOStream`, which write with a system call
   and use no event loop;
6. does the request, and exits with its code.

The holder waits for the end of the copy, and answers its exit code to the client.

The holder ran in a job of `bounded-run` with a cap of 6 GB, through `julia-worktree run`. The
measure ran in a second job with a cap of 2 GB, and the limit test in a third job with a cap of
1 GB. So the control group of each client was that of its job, and not that of the holder.

## The times

20 clients for each row, one after the other. Each time starts at the start of the client. The
first output is the first byte on the terminal. The end is the time when no process holds the
terminal. Each cell gives the median, with the least and the most.

| the request | first output, plain holder | end, plain holder | first output, holder with the output code | end, holder with the output code |
|---|---|---|---|---|
| a fork that only exits | | 3.5 to 3.9 ms | | 3.4 to 3.7 ms |
| `show`: print what the fork got | 27.6 ms (14.4 to 38.4) | 46.0 ms (33.9 to 57.0) | 2.0 ms (1.8 to 20.3) | 3.7 ms (3.5 to 25.4) |
| the part `test_reference_builder`, 61 checks | 137.9 ms (123.7 to 148.4) | 149.7 ms (136.3 to 159.9) | 31.1 ms (14.5 to 41.0) | 37.0 ms (18.8 to 50.9) |
| the part `test_search_query`, 61 checks | 124.0 ms (117.1 to 134.0) | 325.4 ms (317.5 to 335.2) | 107.0 ms (99.9 to 114.5) | 235.1 ms (230.7 to 245.3) |
| the part `test_kernel_layering`, 13 checks | 630.3 ms (614.4 to 642.4) | 645.5 ms (628.4 to 656.5) | 524.2 ms (508.6 to 548.6) | 538.3 ms (522.0 to 562.5) |

The first fork that only exits took 19.5 ms in the plain run. It was the first request of its
kind after 20 requests of another kind. The table gives the other two.

**The plain holder** has standard streams of the event loop, as each Julia process has. The
recorded calls of the test package hold the code for an output to such a stream. A fork writes
to a stream of the type `IOStream`, so it compiles the code of its output: about 26 ms for
`show`, and about 100 ms for a part.

**The holder with the output code** ran `show` and one other part, `test_inversion`, one time
before it waited, with streams of the type `IOStream` that write to no file. This run is not in
the design: a holder runs no code of a project. It shows the time that a fork has when the
recorded calls hold the code for the stream type of a fork.

`test_search_query` runs for 0.2 s, and most of that is a compile of its own.
`test_kernel_layering` runs for 0.5 s. A copy of the parent of the probe H1 shows the same run
times for these two parts.

## The limit of the job of the client

One client in a job with a cap of 1 GB: `client SOCKET allocate 3000`. The fork takes memory in
pieces of 16 MB and writes each page.

| | |
|---|---|
| the last output of the fork | `allocated 768 MB` |
| the job of the client: exit code | 137 |
| the job of the client: largest memory | 1,073,741,824 bytes, which is its cap |
| the job of the client: out-of-memory kills | 1 |
| the answer of the holder | 137, which is 128 and the signal 9 |
| the holder after it: memory of its job | 313.1 MB, as before the request |
| the next request to the holder | served |

The pages that the fork shares with the holder count for the job of the holder. Each page that
the fork writes after its move counts for the job of the client. So the fork moves into the
control group of the client as its first step.

The move needs no special right here: the two jobs are services of the same user, below one
control group that belongs to that user.

## What a fork needs, as the probe found

1. **Its own file for the compiler.** The compiler of Julia writes machine code through an open
   file of the memory of its process (`/proc/PID/mem`). A fork has the file of the holder. The
   first check ran with no step for it: each fork that compiled wrote into the memory of the
   holder, and stopped with a segmentation fault. The probe opens the memory of the fork in the
   place of that file. The copy-writes probe does the same. A Julia that supports a fork must do
   this step itself.
2. **Standard streams with no event loop, or an event loop of its own.** The standard streams of
   the holder belong to its event loop, and a fork shares the files of that loop with the
   holder. The probe gives the fork streams of the type `IOStream`. The buffer mode of such a
   stream must be set to none, so that an output comes at once.
3. **The code for its output.** The stream type of a fork must be the stream type of the run
   that recorded the calls. If not, each fork compiles the code of its output.
4. **A copy of the descriptor for each standard stream.** The probe H4 found this. A stream on
   descriptor 1 itself loses the output after a block `redirect_stdout(devnull) do`: the end of
   the block can not put the file back. Julia gives its standard streams a copy of the
   descriptor at its start, and the fork does the same now.

The probe H4 gives a Julia that does the step 1 itself, and that gives the fork an event loop of
its own: [../fork-threads/README.md](../fork-threads/README.md). With that Julia, the holder
calls `jl_reinit_forked_child` in each fork, and the option `--threads N,M` starts the threads
of the fork.

## Not examined

- A signal of the terminal. Ctrl-C goes to the client, because the fork is not in the process
  group of the terminal. The client must send the signal on to the fork. The probe client
  does not.
- The time bound of `bounded-run`. The runner sends its signals to the process group of the
  command, and the fork is not in it. The end of the control group stops the fork. The probe
  did not try it.
- Many clients at one time. The probe holder serves one client and waits for its fork.
- The input from the terminal, the size of the terminal and its colors.
- A part that uses a timer or a file of the event loop in the fork. Each part of this probe
  passed.
- The limits of the client that are not in its control group: the limits of `ulimit`, and the
  file mode mask.
- The sandbox. The holder ran in the sandbox of `julia-worktree run`, with no network. A fork
  has the sandbox of the holder, and not that of the client.
- Who can ask. Each process of the user that reaches the socket file can ask for a fork.

## How to run

```bash
cc -O2 -o client client.c

# the holder, in a worktree of projectured-julia, in a job of its own; the environment must
# give the test package the recorded calls in its image
julia --startup-file=no --threads=1 --gcthreads=1,0 --project=environment/all \
    holder.jl SOCKET ProjecturedKernelTest test_kernel [--warm test_inversion] [--threads 2,1]

# the measure, in a second job: 20 clients for each kind and each part
python3 measure.py ./client SOCKET rows.tsv 20 test_reference_builder test_search_query test_kernel_layering

# the limit: one client in a job with a cap of 1 GB
./client SOCKET allocate 3000

# the names of the parts of the suite
./client SOCKET list

# the end of the holder
./client SOCKET stop
```

## The files

| File | What it is |
|---|---|
| `holder.jl`, `client.c`, `measure.py` | the probe |
| `record/rows-plain.tsv` | the rows of the measure with the plain holder |
| `record/rows-warm.tsv` | the rows of the measure with the holder that has the output code |
| `record/limit.txt` | the log and the result of the job of the limit test |
