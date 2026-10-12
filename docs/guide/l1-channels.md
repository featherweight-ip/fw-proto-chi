# L1: channels and links

L1 is CHI's protocol layer at flit granularity: **one call carries one
protocol flit on one channel**. It is the layer the transactors implement
exactly, and the layer every higher layer is built on.

## The four channel APIs

There is one interface class per (link, direction), and one task per channel.
Every method is a `task`, because a pin-level implementation blocks for
credit.

| API | Methods | Direction |
|---|---|---|
| {sv:class}`chi_rn_tx_if` | `req`, `rsp`, `dat` | RN → interconnect |
| {sv:class}`chi_rn_rx_if` | `rsp`, `dat`, `snp` | interconnect → RN |
| {sv:class}`chi_sn_rx_if` | `req`, `dat` | interconnect (HN) → SN |
| {sv:class}`chi_sn_tx_if` | `rsp`, `dat` | SN → interconnect |

These give the two link shapes CHI has (IHI0050H B13.6). RN-F, RN-D and RN-I
share the RN shape: RN-I has no RXSNP channel, so an RN-I endpoint treats an
inbound `snp` as an error, and the RN transactor drops the channel with
`HAS_SNP = 0`.

```systemverilog
typedef fw_socket #(chi_rn_tx_if, chi_rn_rx_if) chi_rn_socket_t;   // RN side
typedef fw_mirror #(chi_rn_tx_if, chi_rn_rx_if) chi_rn_mirror_t;   // ICN side
typedef fw_socket #(chi_sn_tx_if, chi_sn_rx_if) chi_sn_socket_t;   // SN side
typedef fw_mirror #(chi_sn_tx_if, chi_sn_rx_if) chi_sn_mirror_t;   // ICN side
```

## Implementing a link side: IMP macros

Each macro declares a member `NAME` that is both the socket (or mirror) and
its inbound implementation, and redirects inbound channel `<ch>` to the
component's `NAME_<ch>` task. Use it inside the class body with a trailing
`;`, and construct the member in `build()`: `NAME = new(this);`.

| Macro | Member type | You implement |
|---|---|---|
| {sv:macro}`FW_CHI_RN_SOCKET_IMP` `(IMP, NAME)` | `chi_rn_socket_t` | `NAME_rsp`, `NAME_dat`, `NAME_snp` |
| {sv:macro}`FW_CHI_RN_MIRROR_IMP` `(IMP, NAME)` | `chi_rn_mirror_t` | `NAME_req`, `NAME_rsp`, `NAME_dat` |
| {sv:macro}`FW_CHI_SN_SOCKET_IMP` `(IMP, NAME)` | `chi_sn_socket_t` | `NAME_req`, `NAME_dat` |
| {sv:macro}`FW_CHI_SN_MIRROR_IMP` `(IMP, NAME)` | `chi_sn_mirror_t` | `NAME_rsp`, `NAME_dat` |

Outbound calls go through the member's `t` handle, which is resolved once at
connect: `chi.t.req(f)`. A component may hold several link sides.
{sv:class}`chi_test_home`, for example, holds an RN mirror `rn` and an SN
mirror `sn`, and {sv:class}`chi_rn_link_tap` holds a mirror facing the node
and a socket facing the interconnect.

```{important}
**Channels are independent** (IHI0050H B13.4.1). An inbound implementation
must not block indefinitely on RSP or DAT, and must not wait on any other
channel's progress. Queue per channel and drain each queue from its own
process; never funnel channels through one queue.
```

## Scripted endpoints

{sv:class}`chi_l1_rn_ep`, {sv:class}`chi_l1_icn_rn_ep`,
{sv:class}`chi_l1_sn_ep` and {sv:class}`chi_l1_icn_sn_ep` are complete link
sides for tests: each holds its side's socket or mirror as `chi`, sends by
calling `chi.t.<ch>(f)`, and queues every inbound flit in a per-channel
{sv:class}`chi_l1_inbox`. Setting an inbox's `stall` bit makes its imp block.
At pin level that is the receiver withholding credit. This is how
`l1_basic` holds one channel and checks that the others still flow.

```systemverilog
chi_req_flit_t req = '0;
chi_rsp_flit_t got;
req.opcode = CHI_REQ_READ_NO_SNP;
req.txn_id = 12'h5;
env.rn.chi.t.req(req);              // RN sends a request
env.icn_rn.req_in.get(got);         // the interconnect side receives it
```

## Link configuration and the masked contract

{sv:class}`chi_link_cfg` mirrors the B16 interface properties that set the
wire layout: `NodeID_Width`, `Req_Addr_Width`, `Data_Width`, the RSVDC, MPAM,
MEC and StreamID widths, and the PBHA, Data_Check and Data_Poison options.
Both ends of a link must agree. `compatible()` names the first property that
differs.

The class layer carries maximum-width flits, so a link narrower than the
maximum delivers each flit **masked** to its configuration. The `mask_req`,
`mask_rsp`, `mask_snp` and `mask_dat` functions are that projection, and they
define the L1 contract precisely: *what arrives is mask(what was sent)*. A
direct TLM bind does not mask. A test that wants one expectation for every
view sends pre-masked flits.

{sv:class}`chi_wire` packs a class-level flit into the wire layout of one
configuration, and unpacks it again, in the field order of IHI0050H B13.9.
For every flit, `unpack(pack(f)) == cfg.mask(f)`. Overlaid fields
(ReturnNID / StashNID / DataTarget, …) are packed unions in the class struct,
so whichever alias was set round-trips unchanged.

The cores and wrappers take the same properties as a
{sv:type}`chi_link_param_t` struct; {sv:func}`chi_link_cfg::from_param` and
`to_param()` convert between the two.

## Link control

{sv:class}`chi_link_ctrl_if` is the one window L1 users get onto L0 state.
There is one handle per link **end**:

| Method | Meaning |
|---|---|
| `set_up(1)` / `set_up(0)` | keep this end's TX link up / let it go down when idle |
| `state()` | `{TXLINKACTIVEREQ, TXLINKACTIVEACK, RXLINKACTIVEREQ, RXLINKACTIVEACK}` |
| `wait_run()` / `wait_stop()` | both directions in RUN / in STOP |

Traffic never needs `set_up()`. An end with a flit to send brings its link
up, and an end follows the remote side's activation and deactivation
(IHI0050H B14.6.1). In `tlm` the handle is {sv:class}`chi_link_ctrl_tlm`, a
link that is up while asked to be. In `xtor` it is
{sv:class}`chi_link_ctrl_xtor_bridge` over the wrapper's control core.
