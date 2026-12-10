# A trial base shows what the outside packages cost

> **Status (2026-12-10):** in progress on the branch `base-trial`. The owner chose the way of the
> measure (D1). All steps are done on the branch; a land on `main` needs the word of the owner.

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
2. [x] The list of the functions (P2, P5). Done 2026-12-10: `bench/base_trial.jl list`, 43 s.
   Of the functions with machine code in the image of step 1: 78,558 go to the list (a method of
   an outside package, for outside types only), 69,787 have a method of a package of the owner,
   42,133 have a method of an outside package with a type of the owner in their argument types,
   and 376 (0.5 %) are left out because their statement does not read back. The list by the
   package of the method: `Base` 54,533, `Core` 4,487, `Unitful` 3,737, `Compiler` 3,258,
   `FixedPointNumbers` 1,324, `PrettyTables` 1,320, `CompilerServer` 1,087, `DataFrames` 894,
   `SimpleDirectMediaLayer` 619, and less for each other package. `bench/base_trial.jl project`
   writes the trial project: 120 outside packages.
   Facts:
   - The manifest of the IDE names 7 libraries by a path (`JpegTurbo_jll`, `Libtiff_jll`,
     `SDL2_gfx_jll`, `SDL2_mixer_jll`, `alsa_plugins_jll`, `libpng_jll`, `libwebp_jll`): the
     stand-ins of the folder `stand_in` and others. An outside package needs each of them, so they
     are outside packages. The rule of P2 says so: a path package that a package of no path needs
     is not of the owner.
   - The methods of `Main` are the methods of the walk itself and of the application. The trial
     project has none of them, so they are not in the list.
   - In our Julia, `Type{X}` and `Core.TypeEgal{X}` are kinds of their own, not data types. The
     walk looks inside them for a type of the owner; about 12,000 functions have one only there.
   - A statement has the form `precompile(<signature>, which(<signature of the method>))`. It
     compiles the exact specialization, also for an abstract signature, for which
     `precompile(Tuple{...})` gives `false` (about 2,500 functions).
   - `precompile(Tuple{...} where T)`, a signature with a type variable at the top, stops our
     Julia with a segmentation fault in `egal_normalize_hint_types` (`src/gf.c`), which reads the
     `UnionAll` as a tuple type. The upstream `master` of 2026-12-04 has the same code. Probe:
     `julia -e 'precompile(Tuple{typeof(sum), Vector{T}} where T<:Integer)'`. The method form
     does not reach that function.
   - The walk reads each statement back in a module that names the outside packages, as the
     module of the statements of a build does, and it keeps a statement only when it gives the
     same specialization. `repr` names the types of `Base.Compiler` as `Compiler.X`, and the walk
     writes `Base.Compiler.X`. `Unitful` prints its dimensions in a form that does not parse
     (`𝐋^2 𝐌 𝐓^-2`), so the walk prints a value of a type parameter as a call of its constructor
     when `repr` does not read back. The 376 statements that still do not read back are in
     `unread.jl`: operators such as `*%`, and types with a type variable and a value of `Unitful`.
   - The list also holds the functions that the walk compiles for itself. Most of them are in the
     system image of Julia, so a build gives them no part.
   - The project writes each relative path of the manifest as an absolute path, so the stand-ins
     load from the folder of the trial project.
3. [x] The first build of the trial base (P3, P4, P5). Done 2026-12-10, 16:57 to 17:00, the
   branch `base-trial`, one job with 8 cores, an empty store, a load average of 5 to 7 on 32
   processors. The time of its line of `builds.txt`: 199.0 s; the load of the packages 1.8 s,
   the statements 6.6 s, the compile of the program 164.7 s (92,913 functions), the write of the
   image 17.3 s, the results process 2.6 s. The peak memory of the job: 7.0 GiB. Each of the
   78,558 statements compiled. The image: 486 MiB, against 1.1 GiB for the image of step 1.
   A second sample, 17:01 to 17:05, ran while tests of another session raised the load average to
   27: 263.0 s, the compile 228.6 s, 6.5 GiB. The tests of other sessions run outside
   `bounded-run` and can use the cores of the job, so the first sample is the result.
4. [x] The results in section 4.

Each step is one commit on the branch `base-trial`. A land on `main` needs the word of the owner.

## 4. The results

| | the first build of the IDE (step 1) | the first build of the trial base (step 3) |
| --- | --- | --- |
| the time of the build | 653.2 s | 199.0 s |
| the compile of the program | 509.2 s, 110,031 functions | 164.7 s, 92,913 functions |
| the write of the image | 51.9 s | 17.3 s |
| the peak memory of the job | 14.0 GiB | 7.0 GiB |
| the image | 1.1 GiB | 486 MiB |

What the numbers show:

- The base of the outside packages is about a third of the work of a first build of the IDE: 199
  s of 653 s, and 164.7 s of the 509.2 s of the compile.
- By the count of functions, the outside part is large (92,913 against 110,031 in the counts of
  the compile), but each of its functions takes less time to compile than a function of the
  owner. The counts of the two builds are not counts of one set: the count of the trial includes
  functions that the IDE build does not compile again.
- The peak memory of the trial base is half that of the IDE build.

An estimate of the assistant, not a measure: a first build of the IDE that starts from such a base
takes about 450 s in place of 653 s, if the times add. A build that starts from a base is not in
this plan, so it is not measured.

## Not in this plan

The base image itself: a first build that starts from a base, the name of a base (rule 2 of
decision 9), and a store for each machine.
