#!/bin/bash
# Teeth check (design §7.3): plant one bug at a time in a copy of the cores
# and require the formal run to FAIL. A property set that passes a broken
# design proves nothing. Usage: teeth.sh <workdir>
set -u
here=$(cd $(dirname $0) && pwd)
src=$here/../../src/cores
work=${1:-$here/teeth_work}
rm -rf $work; mkdir -p $work
fails=0

# name ~ file ~ sed expression ~ mode ~ depth
mutants=(
  "corrupt-data~chi_link_tx_core.sv~s/if (send)      flit <= in_flit;/if (send)      flit <= in_flit ^ (FLIT_W'(1) << (FLIT_W-1));/~bmc~16"
  "send-without-credit~chi_link_tx_core.sv~s/assign in_ready = run \&\& (credits != 4'd0);/assign in_ready = run;/~bmc~16"
  "lcrd-return-keeps-credit~chi_link_tx_core.sv~s/credits <= credits + {3'b0, lcrdv} - {3'b0, use_crd};/credits <= credits + {3'b0, lcrdv} - {3'b0, send};/~bmc~24"
  "overissue-credit~chi_link_rx_core.sv~s/wire give = run \&\& ((count + {1'b0, outstanding}) < 5'(DEPTH)) \&\&/wire give = run \&\&/~bmc~16"
  "credit-in-activate~chi_link_rx_core.sv~s/wire run = linkactivereq \&\& linkactiveack;/wire run = linkactivereq;/~bmc~16"
  "skip-lcrd-return~chi_link_tx_core.sv~s/wire lret = deact \&\& (credits != 4'd0);/wire lret = 1'b0;/~cover~40"
  "txreq-rises-early~chi_link_ctrl_core.sv~s/wire tx_rise  = tx_stop \&\& !rxlinkactiveack \&\&/wire tx_rise  = tx_stop \&\&/~bmc~24"
  "rxack-falls-early~chi_link_ctrl_core.sv~s/wire rx_fall  = rx_deact \&\& !txlinkactivereq \&\&/wire rx_fall  = rx_deact \&\&/~bmc~24"
)

for m in "${mutants[@]}"; do
  IFS='~' read -r name file expr mode depth <<< "$m"
  d=$work/$name
  mkdir -p $d/src
  cp $src/*.sv $d/src/
  sed -i "$expr" $d/src/$file
  if cmp -s $src/$file $d/src/$file; then
    echo "TEETH $name: mutation did not apply -- FAIL"; fails=$((fails+1)); continue
  fi
  if $here/run_sby.sh $mode $depth $d/run $d/src > $d/log 2>&1; then
    echo "TEETH $name: NOT caught ($mode) -- FAIL"; fails=$((fails+1))
  else
    echo "TEETH $name: caught ($mode)"
  fi
done

if [ $fails -ne 0 ]; then echo "teeth: $fails mutant(s) survived"; exit 1; fi
echo "teeth: all ${#mutants[@]} mutants caught"
