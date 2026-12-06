# The scripts of the probes

> **Kind:** study · **For:** developer · **Status:** current · **Stands on:** [architecture.md](../../design/architecture.md)

These scripts are the probes that `documentation/design/architecture.md` cites in the sections
11.6 and 11.7. They are no part of the package: they change no file of it, and
no test runs them. Each one runs in a Julia process that starts from an image
of a build, on Linux, with the Julia of this package.

| script | what it shows | section |
|---|---|---|
| `pg_explore.jl` | the place of the image in a process, and the header of an object of the image | 11.6 |
| `pg_probe.jl <case>` | the pages of the image that one statement writes, by the soft-dirty bits of Linux and by a compare with a copy, and the object of each word that differs | 11.6 |
| `pg_time.jl` | the times of the steps of the page check for 1 GiB of memory | 11.6 |
| `pg_facts.jl` | the layouts of the runtime objects that the walk of the owners reads | 11.6 |
| `pg_owner.jl <case> <pattern> [KernelModule.jl]` | the owner of each word that one statement changes, by a walk of the tables of the runtime before the statement | 11.6 |
| `pg_fork.jl <case> [KernelModule.jl]` | the content of before by a copy of the process (`fork`) | 11.6 |
| `pg_start.jl` | what a plain Julia process has when it starts with the image of an application: the packages that are loaded, and the time of a `using` of each one | 11.7 |

The wrappers start a script with the image and the environment that it needs.
Each wrapper names the folders of one machine in its first lines; change them
for another machine.

- `pg_small.sh <script> [arguments]`: a process that starts from the image of
  the gate of the executable (`test/gates/executable.jl`, the small test
  project). The variable `PG_APP` names the work folder of that gate.
- `pg_big.sh <script> [arguments]`: a process that starts from the image of a
  build of a large project.
- `pg_design.sh [facts | own-small | own-big | fork]...`: the cases of the
  tests of the design of section 11.6, each in a process of its own. The
  results go to the folder that `PG_RESULTS` names.
- `pg_start.sh`: the processes of the table "The start of a plain process" of
  section 11.7.

Run each wrapper in a job with a memory limit. `pg_time.jl` holds an array of
1 GiB and a copy of it, and a process with the image of a large project needs
the memory of that image.
