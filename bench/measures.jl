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
             the build process, in MiB.
  llvm       the `julia_` text symbols of the `.so` files of the new package
             files: the functions that the writer compiled with LLVM itself.
             The code of a part has a `japart_` name.
  kept/new   the parts of the pool that served the writers of the step, and the
             parts that the step compiled, from the manifests of its products.
  output     whether the workload of the project, in a new process with the
             environment of the build, prints the text of stock in the same
             step. "REBUILT": the workload wrote a package file, so it did not
             run the code of the build.
"""

function gen_read_rows(file)
    lines = readlines(file)
    head = split(lines[1], ",")
    return [Dict(zip(head, split(l, ","))) for l in lines[2:end] if !isempty(l)]
end
