#!/bin/bash
# The small probe: five kinds of edit of the package P, each written as a file
# of changes and loaded by a new process.
#   documentation/study/probes/changes/kinds.sh <julia with session-methods.patch> <work dir>
J="$1"; W="$2"; H="$(cd "$(dirname "$0")" && pwd)"
export JULIA_DEPOT_PATH="$W/depot:"
for kind in body closure newname const struct; do
  rm -rf "$W/out"; mkdir -p "$W/out"
  echo "=================== $kind"
  "$J" --startup-file=no --threads=1 --project="$H/P" "$H/write.jl" "$W/out" $kind 2>&1 | grep -v '^Precompiling\|dependency successfully'
  [ -f "$W/out/Changes.o.a" ] || { echo "no file of changes"; continue; }
  "$J" --startup-file=no "$H/link.jl" "$W/out" 2>&1 | tail -1
  "$J" --startup-file=no --threads=1 --project="$H/P" --trace-compile=stderr "$H/load.jl" "$W/out" names 2>&1 | grep -v '^precompile(Tuple{typeof(Base\.\|^precompile(Tuple{Base\.\|^precompile(Tuple{typeof(Core\.\|Main\.\|TypeEgal'
done
