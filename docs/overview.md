# Architecture

This page explains how the kit fits together. The design document
({doc}`fw-proto-chi-design`) records how each decision was reached and what
was rejected. This page covers what was built.

## The layers

```{graphviz}
:align: center
:caption: Layers. User code holds API handles only; every arrow is an fw-hdl bind.

digraph layers {
  rankdir=TB; newrank=true;
  node [shape=box, style="rounded,filled", fillcolor="#f4f6fa", fontname="Helvetica", fontsize=11];
  edge [fontname="Helvetica", fontsize=9];

  user [label="test / model code", shape=box, style="rounded,dashed", fillcolor=white];

  subgraph cluster_l3 { label="L3 memory"; style=dashed; color="#888888"; fontname="Helvetica"; fontsize=10;
    mem [label="chi_to_mem\n(fw_mem_if)"]; }
  subgraph cluster_l2 { label="L2 transaction"; style=dashed; color="#888888"; fontname="Helvetica"; fontsize=10;
    rn [label="chi_rn_adapter\n(RN-I)"]; home [label="chi_test_home\n(ICN + HN)"]; sn [label="chi_sn_adapter\n(SN)"]; model [label="chi_mem_model\n(chi_xact_if)"]; }
  subgraph cluster_l1 { label="L1 channel  —  one flit per call"; style=dashed; color="#888888"; fontname="Helvetica"; fontsize=10;
    rnl [label="RN link\nchi_rn_socket_t ⇄ chi_rn_mirror_t", shape=cds]; snl [label="SN link\nchi_sn_socket_t ⇄ chi_sn_mirror_t", shape=cds]; }

  user -> mem [label="read / write"];
  user -> rn [label="xact()", style=dashed];
  mem -> rn [label="xact()"];
  rn -> rnl; rnl -> home; home -> snl; snl -> sn;
  sn -> model [label="xact()"];
  {rank=same; rn; home; sn; model}
}
```

L0, the link layer, sits under each L1 link in the `xtor` view (below). The
network layer (system address map, TgtID routing) belongs to whatever plays
home or interconnect. The kit's own interconnect is the minimal
{sv:class}`chi_test_home`.

**L1 never carries link messages.** LCrdReturn flits, L-credits and
LINKACTIVE are invisible above L0. The only window onto link state is the
small link-control API, {sv:class}`chi_link_ctrl_if`.

## Bidirectional binding: sockets and mirrors

A CHI endpoint both calls and is called. An RN sends REQ, RSP and DAT, and it
receives RSP, DAT and SNP. fw-hdl's `fw_socket #(I, E)` and
`fw_mirror #(I, E)` cover both directions with a single bind.

| Class | Calls | Provides | Held by |
|---|---|---|---|
| `fw_socket #(I, E)` | `I` | `E` | the node: an RN, an SN |
| `fw_mirror #(I, E)` | `E` | `I` | what the node plugs into: the interconnect, or a bridge to pins |

Both sides name a link by the same `<I, E>`, named from the node's side (`I`
is what the node sends, `E` what it receives). One `connect()` wires both
directions. A socket accepts only a mirror of the same `<I, E>`, so binding
two RNs together, or an RN link to an SN link, is a compile error. The kit
defines the two link shapes:

```systemverilog
typedef fw_socket #(chi_rn_tx_if, chi_rn_rx_if) chi_rn_socket_t;   // RN side
typedef fw_mirror #(chi_rn_tx_if, chi_rn_rx_if) chi_rn_mirror_t;   // ICN side
typedef fw_socket #(chi_sn_tx_if, chi_sn_rx_if) chi_sn_socket_t;   // SN side
typedef fw_mirror #(chi_sn_tx_if, chi_sn_rx_if) chi_sn_mirror_t;   // ICN side
```

A component provides its inbound side with an **IMP macro**, which stamps a
member that is both the socket (or mirror) and its inbound implementation.
Each inbound method `<ch>` lands on the component's `<NAME>_<ch>`:

```systemverilog
class my_rn extends fw_component implements fw_runnable;
    `FW_CHI_RN_SOCKET_IMP(my_rn, chi);              // member `chi`, a chi_rn_socket_t
    function void build(); chi = new(this); endfunction
    task run();  chi.t.req(rd_flit);  endtask         // outbound: through `t`
    task chi_rsp(input chi_rsp_flit_t f); ... endtask // inbound, one per channel
    task chi_dat(input chi_dat_flit_t f); ... endtask
    task chi_snp(input chi_snp_flit_t f); ... endtask
endclass

// parent: one line per link
function void connect(); rn.chi.connect(home.rn); endfunction
```

See {doc}`guide/l1-channels` for the four macros and the scripted endpoints
built on them.

## The L1 contract

Every implementation of L1 meets the same contract, whether it is a direct
bind or pins:

- a call returns when the flit has been accepted by the other side (TLM), or
  credited and sent (pins);
- per channel, flits arrive in call order, unchanged, never dropped or
  duplicated. *Unchanged* means masked to the link configuration,
  {sv:func}`chi_link_cfg::mask_req` and friends;
- channels are independent: a call on one channel never waits on another
  (IHI0050H B13.4.1);
- link flits (LCrdReturn, opcode 0) never cross L1.

Because L1 is defined to be the wire, the link-layer proof of per-channel
integrity and order **is** the refinement between the two views. A result
obtained against the TLM bind carries to the pins with no further work.

## Views: one test, two implementations

Tests hold API handles and nothing else. A **view** is the harness that
supplies the implementation behind those handles, and dfm builds every suite
once per view.

::::{tab-set}

:::{tab-item} tlm
Each L1 link is bound directly, socket to mirror, through a TLM tap
({sv:class}`chi_rn_link_tap`, {sv:class}`chi_sn_link_tap`) that publishes
every flit to the monitor. Link control is the trivial
{sv:class}`chi_link_ctrl_tlm`.

```text
RN side ── tap ── ICN side              SN side ── tap ── HN side
```
:::

:::{tab-item} xtor
Each L1 bind goes through a bridge, a signal-level transactor, real CHI pins,
the opposite transactor and its bridge. A {sv:mod}`chi_link_checker` sits on
every channel and a {sv:mod}`chi_link_ctrl_checker` on every component's
handshake outputs.

```text
RN side → chi_rn_xtor_bridge → chi_rn_xtor ══pins══ chi_icn_rn_xtor → chi_icn_rn_xtor_bridge → ICN side
SN side → chi_sn_xtor_bridge → chi_sn_xtor ══pins══ chi_icn_sn_xtor → chi_icn_sn_xtor_bridge → HN side
```
:::

::::

A test that passes in `tlm` and fails in `xtor` has found a transactor bug,
by construction. A one-bit bug planted in the RSP bridge fails 7 of 7 tests
in `xtor` and none in `tlm`.

## Types: maximum width above L0, parameters below

The class layer is **not** parameterized. Its flit structs
({sv:type}`chi_req_flit_t`, {sv:type}`chi_rsp_flit_t`,
{sv:type}`chi_snp_flit_t`, {sv:type}`chi_dat_flit_t`) carry every Issue H
field at its widest, so one flit type serves every link configuration. The
cores and wrappers **are** parameterized, by one {sv:type}`chi_link_param_t`.
The two meet in exactly one place, the bridge: it builds a
{sv:class}`chi_link_cfg` from the wrapper's parameters, so the class side and
the pins cannot disagree. {sv:class}`chi_wire` packs and unpacks between the
two forms.

## What is fw-hdl-free

The split follows fw-proto-wb, so that a UVM VIP or a formal flow can take
everything below the class layer without fw-hdl:

| fw-hdl-free, synthesizable | Built on fw-hdl |
|---|---|
| {sv:package}`chi_types_pkg`, {sv:package}`chi_flow_tables_pkg`, {sv:package}`chi_flow_fsm_pkg`, {sv:package}`chi_home_plan_pkg`, the link cores and checkers, the transactor wrappers and {sv:interface}`chi_link_xtor_if` | {sv:package}`fw_proto_chi_pkg` (APIs, adapters, Home, checker, monitor), {sv:package}`fw_proto_chi_xtor_pkg` (bridges) |
