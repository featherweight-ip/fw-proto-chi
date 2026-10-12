#!/bin/bash
# Run SymbiYosys on the link-layer harness outside formal.sby (which has no
# prove mode). Usage: run_sby.sh <mode: bmc|prove|cover> <depth> <workdir> [src-dir]
# src-dir defaults to the repo's src/cores (teeth.sh passes a mutated copy).
# Extra sv2v defines come from $FV_DEFINES (e.g. "-DFV_CONTROL_ONLY"); a
# parameter override for the harness from $FV_CHPARAM (e.g. "-set DEPTH 4").
set -e
mode=$1; depth=$2; work=$3
here=$(cd $(dirname $0) && pwd)
src=${4:-$here/../../src/cores}
mkdir -p $work
sv2v --exclude=Assert -DFORMAL $FV_DEFINES \
  $src/chi_link_tx_core.sv $src/chi_link_rx_core.sv $src/chi_link_ctrl_core.sv \
  $src/chi_link_checker.sv $src/chi_link_ctrl_checker.sv \
  $here/chi_link_fv.sv > $work/chi_link_fv.v
cat > $work/chi_link_fv_$mode.sby <<SBY
[options]
mode $mode
depth $depth

[engines]
smtbmc boolector

[script]
read_verilog -sv -DFORMAL chi_link_fv.v
${FV_CHPARAM:+chparam $FV_CHPARAM chi_link_fv}
prep -top chi_link_fv

[files]
$work/chi_link_fv.v
SBY
cd $work && sby -f chi_link_fv_$mode.sby > chi_link_fv_$mode.log 2>&1 && rc=0 || rc=$?
tail -3 $work/chi_link_fv_$mode.log
exit $rc
