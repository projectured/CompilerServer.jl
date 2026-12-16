"""
    CompilerServer

Reactive and incremental compilation of Julia packages and binaries. A server
keeps the program loaded, applies each source edit, and compiles only the code
that the edit makes invalid.
"""
module CompilerServer

include("SourceDiff.jl")
include("walk.jl")
include("memory.jl")
include("progress.jl")
include("runtime.jl")
include("loader.jl")
include("child.jl")
include("replay.jl")
include("reach.jl")
include("values.jl")
include("record.jl")
include("order.jl")
include("server.jl")
include("driver.jl")
include("cli.jl")
include("oracle.jl")
include("check.jl")
include("apart.jl")
include("codec.jl")
include("store.jl")
include("provider.jl")
include("write_parts.jl")
include("image.jl")
include("changes.jl")
include("pages.jl")
include("keep.jl")
include("holder.jl")
include("compiler_child.jl")
include("rounds.jl")
include("tree.jl")
include("executable.jl")
include("project.jl")
include("link.jl")
include("workload.jl")

end
