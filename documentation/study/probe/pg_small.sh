#!/bin/bash
# pg_small.sh <script> [arguments]: run a script of this folder in a process that starts from the image of the gate
# of the command (the small test project), as the process of the changes of a build starts.
set -u
S=$(cd "$(dirname "$0")" && pwd)
J=/home/projectured/workspace/julia-compiler-server/usr/bin/julia
G=${PG_APP:-/var/tmp/compiler-server-executable-gate}
export JULIA_LOAD_PATH=@:/home/projectured/workspace/CompilerServer.jl-test-project:@stdlib
export JULIA_DEPOT_PATH=/var/tmp/cs-probe-pages/depot:/var/tmp/julia-compiler-server-depot:
export JULIA_PKG_PRECOMPILE_AUTO=0
script=$1; shift
exec $J --startup-file=no --project=$G/tree/GenApp --sysimage=$G/app.build/base/sys.so --threads=1 --gcthreads=1,0 $S/$script "$@"
