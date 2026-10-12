# Link-layer formal properties

The harness `chi_link_fv.sv` joins two components back to back: one channel
in each direction, a TX core, an RX core and a control core per end, with
FLIT_W=6, DEPTH=2 and IDLE_CYCLES=2. Both components' `up_req`, both input
streams (under the ready/valid rule) and both output readies are free. One
reset at the start. Spec references are to IHI0050H.

| Run | Command | Result |
|---|---|---|
| BMC, every assertion | `dfm run fv` (depth 30) | PASS |
| k-induction, everything except data integrity | `dfm run fv-prove` (`-DFV_CONTROL_ONLY`) | PASS (unbounded) |
| Cover | `dfm run fv-cover` (depth 40) | all reached |
| Teeth | `dfm run fv-teeth` | 8 of 8 mutants caught |

## Assertions

### Pin checker `chi_link_checker`, one per channel and direction

| Property | Spec |
|---|---|
| FLITV, LCRDV, REQ and ACK are low during reset | B14.1.3 |
| FLITV only when FLITPEND was high in the previous cycle | B14.4 |
| FLITV only in RUN or DEACTIVATE | B14.5 Table B14.2 |
| LCRDV only while ACK is high | B14.5 Table B14.2 |
| A flit needs a credit granted in an earlier cycle; at most 15 credits | B14.2.1.1 |
| REQ rises only from STOP and falls only from RUN; ACK rises only from ACTIVATE and falls only from DEACTIVATE | B14.5 Figure B14.5 |
| DEACTIVATE to STOP only once every credit has been returned | B14.5 Table B14.2 |

### Component checker `chi_link_ctrl_checker`, one per component

Covers the banned output races, B14.6.3.4:
- RXACK does not rise before TXREQ;
- RXACK does not fall before TXREQ;
- TXREQ does not rise before RXACK falls;
- TXREQ does not fall before RXACK rises.

### Harness, per direction

| Property | Meaning |
|---|---|
| `rx.outstanding == tx.credits + LCRDV + FLITV` | Credit conservation: every promised credit is held, in flight, or spent on the flit in flight |
| `rx.occupancy + rx.outstanding <= DEPTH` | The receiver never promises space it doesn't have |
| `checker.credits == tx.credits + FLITV` | The pin-level checker's credit view agrees with the transmitter's |
| `n_in - n_out == occupancy + protocol flit on the wire` | Nothing lost or duplicated |
| The k-th flit accepted at the input is the k-th flit delivered (k free) | **The L1 contract**: in order, unchanged. BMC only (below) |

## Why data integrity is BMC-only

k-induction needs an invariant over the contents of the receive buffer that
relates each entry to the flit recorded at index k. The harness can't read
that memory. BMC to depth 30 covers several complete cycles of activation,
traffic, deactivation and re-activation at DEPTH=2. The other properties
prove unbounded.

## Cover goals

All six are reached within depth 40 (sby reports PASS):
- both links up;
- traffic both ways;
- a stream of 3 flits;
- an LCrdReturn on the wire;
- full deactivation to STOP/STOP;
- re-activation after it.

## Teeth (`teeth.sh`)

Each mutant is applied to a copy of the cores; the run must FAIL.

| Mutant | Caught by |
|---|---|
| corrupt one data bit in the TX core | BMC (integrity) |
| send without a credit | BMC (checker) |
| LCrdReturn does not consume its credit | BMC (checker, conservation) |
| RX issues credits beyond its buffer space | BMC (space bound) |
| RX issues credits in ACTIVATE | BMC (checker) |
| TX never returns credits in DEACTIVATE | Cover (deactivation unreachable) |
| TXREQ rises while RXACK is still high | BMC (race checker) |
| RXACK falls while TXREQ is still high | BMC (race checker) |

Two candidate mutants were rejected as equivalent, so they are not in the
list:
- "use a credit in its arrival cycle": FLITV is registered, so a credit seen
  in cycle N can only be spent in cycle N+1, which is legal at the pins.
- "TXREQ falls before RXACK rises": with both ends running this control
  core, TX can never reach RUN before RX does, so that guard is never what
  stops the transition.
