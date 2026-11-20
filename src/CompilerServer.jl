"""
    CompilerServer

Reactive and incremental compilation of Julia packages and binaries. A server
keeps the program loaded, applies each source edit, and compiles only the code
that the edit makes invalid.
"""
module CompilerServer

include("SourceDiff.jl")

end
