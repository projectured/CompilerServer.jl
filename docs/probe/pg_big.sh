#!/bin/bash
# pg_big.sh <script> [arguments]: run a script of this folder in a process that starts from the image of projectured
# of the last measure, as the process of the changes of a build starts. It reads the image and the sources.
set -u
S=$(cd "$(dirname "$0")" && pwd)
J=/home/projectured/workspace/julia-compiler-server/usr/bin/julia
W=/var/tmp/projectured-julia-sn-depot
T=/home/projectured/workspace/projectured-julia-sn
export JULIA_LOAD_PATH=@:/home/projectured/workspace/CompilerServer.jl-test-project:@stdlib
export JULIA_DEPOT_PATH=/var/tmp/cs-probe-pages/depot:$W/depot:/var/tmp/julia-compiler-server-depot:/home/projectured/.julia:
export JULIA_PKG_PRECOMPILE_AUTO=0 JULIA_PKG_OFFLINE=true JULIA_PKG_GC_AUTO=false
script=$1; shift
exec /usr/bin/time -f "the process: largest %M KB, %e s" $J --startup-file=no --project=$T/build/app/measure \
    --sysimage=$W/command/app.build/base/sys.so --threads=1 --gcthreads=1,0 $S/$script "$@"
