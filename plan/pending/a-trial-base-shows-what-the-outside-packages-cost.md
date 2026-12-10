# A trial base shows what the outside packages cost

> **Status (2026-12-10):** in progress on the branch `base-trial`. The owner chose the way of the
> measure (D1). Steps 1 and 2 are done.

## 1. The ask

Item 3 of the split of 2026-12-10: the measure of section 3.14 of
`the-compiler-server-meets-its-requirements.md` (R35), before a base image of the outside
packages is made.

The problem. A first build of the omnet IDE takes about 6.5 minutes (399.3 s on 2026-12-09). The
outside packages (each package that is not developed as part of projectured or omnet, and is not in
the system image of Julia) hold about 18,700 of its 110,000 functions. Their cost in the time and
the memory of a first build is not known. That cost tells whether a base image of them is worth
its work.

The compile can not give the time of one function: it infers the functions in groups, and it
compiles the groups on many threads at the same time.

## 2. The decisions

The owner, 2026-12-10:

- **D1. A trial base.** "go with option 2, agreed": an image that holds only the outside packages
  and the functions of them that the IDE uses. Its time and its memory show about what a base
  takes out of each first build, and what the base itself costs. The build gets no change.

Proposed by the assistant:

- **P1. The reference.** A first build of the omnet IDE from the main checkouts, into the check
  folder `build/omnet_ide_check` (never into `build/omnet_ide`), with the build environment of
  today. Its stages from `builds.txt` and the peak memory of its job are the reference.
- **P2. The list of the functions.** A process that starts from the image of P1 walks the method
  tables. A function goes to the list when it has machine code in the image, no type of a
  package of the owner is in its argument types, and its method is not of a package of the
  owner. So the list also holds the functions of `Base` for outside types that the system image
  of Julia does not hold; the build gives no part to a function of the system image. A package
  of the owner is a package that the manifest of the IDE names by a path and that no package of
  no path needs, directly or through others. The module `Main` counts as a package of the owner.
  The list is a file of precompile statements.
- **P3. The trial base.** A project whose dependencies are the outside packages of the IDE, with
  their versions from the manifest of the IDE. `julia -m CompilerServer run <store>
  --project=<project> --statements=<list>` makes its first build. Its stages from `builds.txt`,
  the peak memory of its job, and the count of its functions are the result.
- **P4. The same conditions.** P1 and P3 run one after the other, each in one job of
  `bounded-run` with 8 cores, when the load of the machine is low.
- **P5. The tools stay.** The walk and the build of the trial are a script in `bench/`, so the
  base can be measured again after a change.

## 3. The steps

1. [x] The reference build of the IDE in the check folder (P1). Done 2026-12-10, 16:27 to 16:38,
   CompilerServer.jl `45d0847`, the main checkouts of projectured-julia and omnet-julia, one job
   with 8 cores, a load average of about 2 to 3. The time of its line of `builds.txt`: 653.2 s;
   the load of the packages 29.9 s, the compile of the program 509.2 s (110,031 functions), the
   write of the image 51.9 s, the results process 52.4 s. The peak memory of the job: 14.0 GiB.
   Facts: the store of the check folder starts empty, as the store of a new worktree does, so
   each function is compiled; the first build of the IDE of 2026-12-09 had a store with the parts
   of earlier builds, and its compile took 246.4 s. The check build uses the app folder
   `build/app/omnet_ide`, as the build of the IDE does; its manifest is the manifest of P2.
2. [x] The list of the functions (P2, P5). Done 2026-12-10: `bench/base_trial.jl list`, 23 s.
   Of the functions with machine code in the image of step 1: 90,280 go to the list (a method of
   an outside package, for outside types only), 69,709 have a method of a package of the owner,
   and 30,657 have a method of an outside package with a type of the owner in their argument
   types. The list by the package of the method: `Base` 63,853, `Core` 6,768, `Unitful` 3,850,
   `Compiler` 3,258, `FixedPointNumbers` 1,324, `PrettyTables` 1,320, `CompilerServer` 1,087,
   `DataFrames` 894, `SimpleDirectMediaLayer` 619, and less for each other package.
   `bench/base_trial.jl project` writes the trial project: 120 outside packages.
   Facts:
   - The manifest of the IDE names 7 libraries by a path (`JpegTurbo_jll`, `Libtiff_jll`,
     `SDL2_gfx_jll`, `SDL2_mixer_jll`, `alsa_plugins_jll`, `libpng_jll`, `libwebp_jll`): the
     stand-ins of the folder `stand_in` and others. An outside package needs each of them, so they
     are outside packages. The rule of P2 says so: a path package that a package of no path needs
     is not of the owner.
   - The methods of `Main` (549 before the rule) are the methods of the walk itself and of the
     application. The trial project has none of them, so they are not in the list.
   - The list also holds the functions that the walk compiles for itself. Most of them are in the
     system image of Julia, so a build gives them no part.
   - The project writes each relative path of the manifest as an absolute path, so the stand-ins
     load from the folder of the trial project.
3. [ ] The first build of the trial base (P3, P4, P5).
4. [ ] The results in section 4.

Each step is one commit on the branch `base-trial`. A land on `main` needs the word of the owner.

## 4. The results

None yet.

## Not in this plan

The base image itself: a first build that starts from a base, the name of a base (rule 2 of
decision 9), and a store for each machine.
