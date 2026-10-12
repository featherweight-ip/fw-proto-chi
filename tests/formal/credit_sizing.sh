#!/bin/bash
# Credit sizing by formal (design §9 F10): for each receive-buffer DEPTH
# (= L-credits per channel), ask whether one flit per cycle can be SUSTAINED
# for 12 consecutive cycles (cover). The smallest DEPTH that reaches it is
# the credit round-trip time of the cores; anything above it buys no
# bandwidth. Usage: credit_sizing.sh <workdir> [max-depth]
here=$(cd $(dirname $0) && pwd)
work=${1:-$here/sizing_work}; max=${2:-7}
for d in $(seq 1 $max); do
  if FV_DEFINES="-DFV_RATE -DFV_CONTROL_ONLY" FV_CHPARAM="-set DEPTH $d" \
       $here/run_sby.sh cover 40 $work/depth$d > $work.depth$d.log 2>&1; then
    echo "DEPTH=$d: full rate reachable"
  else
    echo "DEPTH=$d: full rate NOT reachable"
  fi
done
