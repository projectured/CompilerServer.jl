# The measures of `run.jl` (Step 12 of the plan): what each column of
# `results.csv` measures, and the reader of the rows, for `table.jl` and
# `guard.jl`.

const GEN_DEFINITIONS = """
What the numbers measure (one run of each step; the cores are those of the job):
  seconds    the wall time of the calls that write the package files of one step:
             `Base.compilecache` (stock) or `compilecache_with_parts` (parts) for
             each stale package of the chain, in the build process. Each call
             starts a writer process and waits for it. The start of the build
             process and the workload are not in it.
  cpu        the CPU time (user and system, all threads) of the writer
             processes of the step, by `getrusage(RUSAGE_CHILDREN)` of the
             build process.
  peak       the largest resident size of one writer process of the step (the
             writer with the largest peak), by `getrusage(RUSAGE_CHILDREN)` of
             the build process, in MiB. A child reports the peak of its parent
             when that is larger; the build process stays below 240 MiB (with
             CompilerServer: 230 MiB), below the peak of each writer.
  llvm       the `julia_` text symbols of the `.so` files of the new package
             files: the functions that the writer compiled with LLVM itself.
             The code of a part has a `japart_` name.
  kept/new   the parts of the pool that served the writers of the step, and the
             parts that the step compiled, from the manifests of its products.
  output     whether the workload of the project, in a new process with the
             environment of the build, prints the text of stock in the same
             step. "REBUILT": the workload wrote a package file, so it did not
             run the code of the build.

The measures of `measures.csv`, for each step:
  test_seconds        the wall time of one process that runs the test files of
                      the three packages, from its start to its end, with the
                      package files of the build.
  test_failed         the unit files that fail; test_verdict: whether they are
                      the files that fail with stock.
  use_output          whether the entry of the application (the session of use and 60
                      frames) prints the checksums of stock.
  use_trace, exe_trace
                      whether the stack trace of an error in compiled code (the
                      line `trace` of the entry of the application: each frame with its
                      name, its file, its line, and a mark when it is inlined)
                      is that of stock, in the session of use and in the
                      executable.
  use_jit             the methods that that process compiles with the JIT
                      (`--trace-compile`), from its start to its end. exe_jit
                      is the same count in the executable, which must be 0.
  frame_first_ms, frame_p50_ms, frame_p99_ms
                      the time of the first frame, the median and the slowest
                      of the 60 frames (320 x 200 pixels), in that process.
  use_maxrss_mib      the peak resident size of that process, as the process
                      reads it (`VmHWM` on Linux): `Sys.maxrss()` holds the peak
                      of the parent process when that is larger.
  exe_build_seconds   the wall time of `create_app` (stock) or
                      `create_app_with_parts`, in a process of its own; its CPU
                      time and peak are those of its child processes.
  exe_passes          (parts) the passes of that build: 2 when the process
                      that wrote the image in the first pass made new parts,
                      because the image is then written once more by a process
                      that only takes parts. exe_parts_new: the parts that the
                      first pass made. exe_parts_writer: the functions that
                      the writer of the last pass compiled itself, because
                      their part of the store serves no build.
  exe_whole_bytes_differ
                      (parts) the bytes of the system image of the executable
                      of the step that differ from the image of a whole build
                      of the same sources, with an empty store at the same
                      path, into the same folder; -1 when that build fails.
                      Two builds differ in the name of the temporary folder of
                      PackageCompiler and in what follows from it (a symbol,
                      the build id note, two checksums): at most 64 bytes, as
                      two stock builds do. exe_whole_build_seconds: the wall
                      time of that whole build, with its two passes.
  exe_image_bytes     the size of the system image of the executable;
                      exe_app_bytes: the size of the whole folder of the app.
  exe_start_ms        the median of 5 starts of the executable, from the start
                      of the process to its line `ready`.
  exe_output, exe_jit, exe_frame_first_ms, exe_frame_p99_ms, exe_maxrss_mib
                      as for the session of use, in the executable.
  package_ji_bytes, package_so_bytes
                      the bytes of the newest `.ji` and `.so` files of the
                      three packages in the depot of the step, summed.
  whole_bytes_differ  (parts) the bytes of the six package files of the step
                      that differ from a whole build of the same sources with
                      an empty store into the same depot; -1 when a file is
                      missing. whole_files_differ: the files that differ.
  build_cpu_use       the CPU time of the writers of the step over their wall
                      time and the cores of the job.
  agents_*            N worktrees at the same time, each with its own edit of a
                      leaf function, its build and its tests: the wall time
                      from the start of the first to the end of the last, the
                      cycles in an hour (N over that time), the longest build,
                      the largest peak of one writer, the failed builds, and
                      the unit files that fail.
"""

function gen_read_rows(file)
    lines = readlines(file)
    head = split(lines[1], ",")
    return [Dict(zip(head, split(l, ","))) for l in lines[2:end] if !isempty(l)]
end

# The rows of `measures.csv` (or of another file of `run.jl` with the same columns).
gen_read_measures(file) = isfile(file) ? gen_read_rows(file) : Dict{SubString{String}, SubString{String}}[]
