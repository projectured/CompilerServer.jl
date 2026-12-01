#!/bin/bash
# pg_design.sh [part...]: the runs of the parts Y6 and Y7 of step SY, each case in a process of its own. The parts:
# facts, own-small, own-big, fork. With no argument it runs each part. The results go to the folder of `PG_RESULTS`.
S=$(cd "$(dirname "$0")" && pwd)
R=${PG_RESULTS:-/var/tmp/cs-probe-pages/results}
mkdir -p "$R"
K=/home/projectured/workspace/projectured-julia-sn/source/kernel/KernelModule.jl
parts=${*:-facts own-small own-big fork}
for part in $parts; do
    case $part in
    facts)
        $S/pg_small.sh pg_facts.jl > $R/facts.txt 2>&1; echo "facts: exit $?" ;;
    own-small)
        for c in loop-export empty gc loop-same loop-push setindex first-call method docstring global; do
            $S/pg_small.sh pg_owner.jl $c '^Gen' > $R/own-$c.txt 2>&1; echo "own $c: exit $?"
        done ;;
    own-big)
        for c in kernel-loop-same kernel-loop-export kernel-loop-push; do
            $S/pg_big.sh pg_owner.jl $c '^Projectured' $K > $R/own-$c.txt 2>&1; echo "own $c: exit $?"
        done ;;
    fork)
        $S/pg_small.sh pg_fork.jl loop-export > $R/fork-loop-export.txt 2>&1; echo "fork loop-export: exit $?"
        $S/pg_big.sh pg_fork.jl kernel-loop-export $K > $R/fork-kernel-loop-export.txt 2>&1; echo "fork kernel-loop-export: exit $?" ;;
    esac
done
