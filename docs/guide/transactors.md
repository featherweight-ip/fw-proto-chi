# L0: link layer and transactors

The signal-level side of the kit. It does everything below the protocol
layer (credits, activation and deactivation, FLITPEND, LCrdReturn) and
nothing above it: it never tracks transactions, never allocates IDs and
never reorders. That keeps its contract an identity per channel, and its
proof small.

## Three generic cores

Every CHI channel in one direction is the same machine at a different width,
so the link layer is three synthesizable cores, written and proven once.
They use no packages and no fw-hdl.

| Core | Job |
|---|---|
| {sv:mod}`chi_link_tx_core` | ready/valid flits in → FLITPEND/FLITV/FLIT out; L-credits in on LCRDV. The credit count is **registered**, so a credit is never used in the cycle it arrives (IHI0050H B14.2.1.1). In DEACTIVATE every held credit is returned as an all-zero flit (LCrdReturn) |
| {sv:mod}`chi_link_rx_core` | FLITV/FLIT in → ready/valid flits out; LCRDV out. Issues credits only against free, unpromised buffer space (`occupancy + outstanding ≤ DEPTH`), consumes LCrdReturn silently, and reports `all_returned` to gate the move to STOP |
| {sv:mod}`chi_link_ctrl_core` | the TX and RX LINKACTIVE four-phase handshakes of one component (STOP → ACTIVATE → RUN → DEACTIVATE), with the banned output races of IHI0050H B14.6.3.4 ruled out structurally |

```{admonition} Credit sizing
:class: tip
The cores' credit loop is exactly 5 cycles (credit registered, counted, flit
registered, received, popped). `dfm run fv-sizing` shows formally that a
receive depth of 5 is the smallest that sustains one flit per cycle, so
`DEPTH = 5` is the default. A depth of 4 costs 20% of DAT bandwidth.
```

```{admonition} Idle hold-off
:class: note
{sv:mod}`chi_link_ctrl_core` waits `IDLE_CYCLES` (default 16) idle cycles in
RUN before a *local* deactivation. Without it, an end with nothing to send
deactivates the moment a peer with something to send brings the link up, and
the two livelock. Every step of that is legal at the pins, which is why only
simulation found it. Following a *remote* deactivation is never delayed.
```

## The node and the four wrappers

{sv:mod}`chi_link_node` is the signal-level body every transactor shares: one
TX core per enabled transmit channel, one RX core per enabled receive
channel, and the control core, all joined to the class-facing
{sv:interface}`chi_link_xtor_if`. The four role wrappers only choose which
channels exist and name the pins as the spec does (IHI0050H B13.8):

| Wrapper | TX channels | RX channels | Use as |
|---|---|---|---|
| {sv:mod}`chi_rn_xtor` | REQ, RSP, DAT | RSP, DAT, SNP (`HAS_SNP`) | an RN driving a real interconnect |
| {sv:mod}`chi_icn_rn_xtor` | RSP, DAT, SNP | REQ, RSP, DAT | an interconnect facing a real RN |
| {sv:mod}`chi_sn_xtor` | RSP, DAT | REQ, DAT | a memory facing a real HN |
| {sv:mod}`chi_icn_sn_xtor` | REQ, DAT | RSP, DAT | an HN facing a real SN |
| {sv:mod}`chi_link_mon_xtor` | – | taps both directions | a passive monitor |

Every wrapper takes the link configuration as one `chi_link_param_t P`
(default `CHI_LINK_PARAM_DEFAULT`), plus `DEPTH`. Pin widths follow from `P`
through {sv:func}`chi_req_flit_w` and its siblings, which reproduce the
spec's totals (REQ 137, RSP 71, SNP 94, DAT 240 bits at NodeID 7, Addr 44,
Data 128).

Port lists are declared with the pin macros {sv:macro}`CHI_TX_PINS`,
{sv:macro}`CHI_RX_PINS` and {sv:macro}`CHI_LINK_PINS`. `CHI_TX_PINS(TXREQ, W)`
declares `TXREQFLITPEND`, `TXREQFLITV`, `TXREQFLIT[W-1:0]` and `TXREQLCRDV`.

```{eval-rst}
.. sv:instance-tree:: chi_rn_xtor
   :depth: 2
```

## The transactor interface

{sv:interface}`chi_link_xtor_if` is **one, unparameterized** interface for
all four wrappers. Flits cross it in wire format at the widest width any
configuration needs, and the wrapper records its own parameters in `p`. So a
bridge's virtual-interface type never varies with the link configuration,
and the bridge builds its {sv:class}`chi_link_cfg` from `p` instead of being
told it separately.

Per channel it has a TX stream into the node and an RX stream out of it.
`send()` and `recv()` move one flit each, blocking. Stream signals are driven
and sampled at the falling edge, so they never race the cores' rising-edge
registers.

## Bridges

A bridge is **the opposite class of the endpoint it serves**. To an RN's
socket, the pins look like an interconnect, so its bridge is a mirror. To an
interconnect's mirror, the pins look like an RN, so its bridge is a socket.

| Bridge | Is a | Serves | Wrapper |
|---|---|---|---|
| {sv:class}`chi_rn_xtor_bridge` | `chi_rn_mirror_t` | an RN's socket | {sv:mod}`chi_rn_xtor` |
| {sv:class}`chi_icn_rn_xtor_bridge` | `chi_rn_socket_t` | an interconnect's RN mirror | {sv:mod}`chi_icn_rn_xtor` |
| {sv:class}`chi_sn_xtor_bridge` | `chi_sn_mirror_t` | an SN's socket | {sv:mod}`chi_sn_xtor` |
| {sv:class}`chi_icn_sn_xtor_bridge` | `chi_sn_socket_t` | a Home's SN mirror | {sv:mod}`chi_icn_sn_xtor` |
| {sv:class}`chi_link_ctrl_xtor_bridge` | export of `chi_link_ctrl_if` | a link-control port | any wrapper |
| {sv:class}`chi_link_mon_xtor_bridge` | port onto `chi_mon_if` | a monitor subscriber | {sv:mod}`chi_link_mon_xtor` |

Outbound, each API call packs the flit ({sv:class}`chi_wire`) and blocks in
`vif.send` until the transmit core takes it, which is when the link has a
credit for it. Inbound, `run()` forks **one process per receive channel**
(`vif.recv` → unpack → `t.<ch>()`), so a stalled channel never holds up
another.

## Binding to pins

`fw_root` binds a class endpoint to a wrapper's `u_if` through a bridge, in
one line per link. The suffix names the *endpoint's* kind:

```systemverilog
`fw_root_begin(chi_env_xtor, u_root, clock, reset)
    `fw_root_bind_socket(rn.chi,   u_rn.u_if,     chi_rn_xtor_bridge)       // bridge is a mirror
    `fw_root_bind_mirror(home.rn,  u_icn_rn.u_if, chi_icn_rn_xtor_bridge)   // bridge is a socket
    `fw_root_bind_socket(sn.chi,   u_sn.u_if,     chi_sn_xtor_bridge)
    `fw_root_bind_mirror(home.sn,  u_icn_sn.u_if, chi_icn_sn_xtor_bridge)
    `fw_root_bind_port(rn_ctrl,    u_rn.u_if,     chi_link_ctrl_xtor_bridge)
    `fw_root_bind_export(fan.in,   u_mon_rn.u_if, chi_link_mon_xtor_bridge)
`fw_root_end
```

`tests/env/xtor/chi_xtor_harness.svh` is the complete example: two links
back to back, a checker on every channel, and pin monitors feeding the flow
checker.

## Pin checkers

{sv:mod}`chi_link_checker` watches one channel of one link direction, from
the pins only: reset values, FLITPEND leading FLITV, FLITV and LCRDV only
while ACK is high, credit range and use, the legal REQ/ACK sequence, and
DEACTIVATE draining to zero credits. {sv:mod}`chi_link_ctrl_checker` watches
one component's handshake outputs for the banned output races. Both use
synthesizable immediate assertions over registered history, so the same file
serves simulation and SymbiYosys. `tests/formal/PROPERTIES.md` maps every
assertion to its spec section.

## Not yet built

Resource Planes and shared credits (the cores have one RP), SYSCO, interface
parity and DataCheck generation, Limited Data Elision expansion, and
synthesizable pack/unpack functions. Today packing is done by
{sv:class}`chi_wire` in the class layer.
