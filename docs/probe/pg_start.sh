#!/bin/bash
# pg_start.sh: start plain Julia processes with the image of the application of projectured of the last measure
# (the image that a program of that build starts with), and print the time and the memory of each one.
set -u
S=$(cd "$(dirname "$0")" && pwd)
J=/home/projectured/workspace/julia-compiler-server/usr/bin/julia
W=/var/tmp/projectured-julia-sn-depot
T=/home/projectured/workspace/projectured-julia-sn
I=$W/command/app/lib/julia/sys.so
export JULIA_DEPOT_PATH=/var/tmp/cs-probe-pages/depot:$W/depot:/var/tmp/julia-compiler-server-depot:/home/projectured/.julia:
export JULIA_PKG_PRECOMPILE_AUTO=0 JULIA_PKG_OFFLINE=true JULIA_PKG_GC_AUTO=false
unset JULIA_LOAD_PATH
echo "MACHINE load: $(cut -d' ' -f1-3 /proc/loadavg)"
for i in 1 2 3; do
  /usr/bin/time -f "  stock image, -e nothing, round $i: %e s, largest %M KB" $J --startup-file=no -e 'nothing'
done
for i in 1 2 3; do
  /usr/bin/time -f "  the image of the application, -e nothing, round $i: %e s, largest %M KB" $J --startup-file=no --sysimage=$I -e 'nothing'
done
for P in $T/build/app/measure $T/environment/all; do
  for i in 1 2; do
    /usr/bin/time -f "  the process, round $i: %e s, largest %M KB" $J --startup-file=no --project=$P --sysimage=$I $S/pg_start.jl
  done
done
