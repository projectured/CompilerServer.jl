# CompilerServer.jl

Reactive and incremental compilation of Julia packages and binaries.

A server keeps the program loaded. After an edit of the sources, it applies
only the changed top-level expressions, and it compiles only the code that the
edit makes invalid. Its goal is that a rebuilt package file or binary equals a
whole build of the same sources.

The package is at its start. It needs Julia master (1.15-DEV).
