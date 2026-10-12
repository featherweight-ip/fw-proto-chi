# fw-proto-chi — CHI Protocol Kit

A [Featherweight-HDL](https://github.com/featherweight-hdl/fw-hdl) **protocol
kit** for AMBA CHI (IHI0050 Issue H). Test and model code talks to CHI through
class-level APIs: one call per flit at the channel layer, or one call per
transaction above it. Behind those APIs sits either a direct transaction-level
bind or real CHI pins, driven by synthesizable, formally proven link-layer
cores.

```{admonition} Status
:class: tip
The link layer (L0), the channel layer (L1) and the non-coherent transaction
layer (L2, RN-I / HN-I / SN-I) are implemented. Every SVUnit suite passes in
both the `tlm` and `xtor` views. The link cores are proven back to back
(BMC, k-induction, cover, teeth), and the transaction-flow automaton is proven
over every request and every 8-message sequence. RN-F, snoops and the
coherent opcodes come next. See {doc}`fw-proto-chi-design` §13.
```

## Four layers, one set of APIs

| Layer | What crosses it | API | Implemented by |
|---|---|---|---|
| **L3** memory | `read` / `write` | fw-hdl `fw_mem_if` | {sv:class}`chi_to_mem` |
| **L2** transaction | one CHI transaction per call | {sv:class}`chi_xact_if` | {sv:class}`chi_rn_adapter`, {sv:class}`chi_sn_adapter`, {sv:class}`chi_test_home` |
| **L1** channel | one protocol flit per call, per channel | {sv:class}`chi_rn_tx_if` / {sv:class}`chi_rn_rx_if`, {sv:class}`chi_sn_tx_if` / {sv:class}`chi_sn_rx_if` | a direct TLM bind, **or** the bridges and signal-level transactors |
| **L0** link | flits on pins, L-credits, LINKACTIVE | CHI pins (B13.8) | {sv:mod}`chi_link_tx_core`, {sv:mod}`chi_link_rx_core`, {sv:mod}`chi_link_ctrl_core` |

L1 is **flit-identical to the wire**: each call is exactly one flit on the
pins, in order, per channel. So the transactors' contract is an identity,
which the link-layer proof establishes, and every L1 and L2 test runs
unchanged on either side of the pins.

::::{grid} 1 2 2 2
:gutter: 3

:::{grid-item-card} {octicon}`rocket` Getting started
:link: getting-started
:link-type: doc

Fetch the dependencies, run the suites and the proofs, and build these docs.
:::

:::{grid-item-card} {octicon}`stack` Architecture
:link: overview
:link-type: doc

The layers, the socket/mirror bind, the L1 contract and the two views.
:::

:::{grid-item-card} {octicon}`book` User guide
:link: guide/index
:link-type: doc

Writing code against L1, L2 and L3; binding to pins; monitoring and checking.
:::

:::{grid-item-card} {octicon}`code` API reference
:link: reference/index
:link-type: doc

Every package, class, module and macro, generated from the sources.
:::
::::

```{toctree}
:maxdepth: 2
:caption: Guide
:hidden:

overview
getting-started
guide/index
verification
build-targets
```

```{toctree}
:maxdepth: 2
:caption: Reference
:hidden:

reference/index
```

```{toctree}
:maxdepth: 1
:caption: Design notes
:hidden:

fw-proto-chi-design
tl-formal-findings
table-teeth-report
table-teeth-formal-report
fw-hdl-changes
```

## Trademarks and the specification

AMBA and CHI are trademarks of Arm Limited. This project is independent and is
not endorsed by Arm. It implements the AMBA CHI Architecture Specification
(IHI0050, Issue H), which is available from Arm. Sources and these pages cite
sections (for example *IHI0050H B14.2*) and transcribe only encodings and
identifiers.
