# CompilerServer.jl

Reactive and incremental compilation of Julia packages and binaries.

A server keeps the program loaded. After an edit of the sources, it applies
only the changed top-level expressions, and it compiles only the code that the
edit makes invalid. A program from a rebuilt package file or binary does what
a program from a whole build of the same sources does. In the deterministic
mode, the rebuilt file also has the bytes of that whole build. The
requirements are in `documentation/requirement/requirements.md`, and the map of
the documents is `documentation/README.md`.

The package is at its start. It needs Julia 1.14 with the changes that
`documentation/design/julia-changes.md` lists.
