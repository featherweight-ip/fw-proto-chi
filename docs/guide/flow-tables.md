# Flow tables and the flow automaton

The spec's transaction-flow rules are kept **as data**, in one YAML file. A
generator turns that file into a synthesizable package, and three consumers
read it: the flow checker (checking), the test Home and the RN adapter
(stimulus: choosing only what is legal), and the coverage goal. One
transcription of the spec checks, generates and covers.

```{graphviz}
:align: center

digraph tables {
  rankdir=LR;
  node [shape=box, style="rounded,filled", fillcolor="#f4f6fa", fontname="Helvetica", fontsize=11];
  edge [fontname="Helvetica", fontsize=9];
  yaml [label="tables/chi_flows.yaml", shape=note, fillcolor="#fff8e1"];
  gen  [label="gen_flow_tables.py", shape=component, fillcolor=white];
  pkg  [label="chi_flow_tables_pkg\n(src/gen, checked in)"];
  fsm  [label="chi_flow_fsm_pkg\nflow automaton"];
  plan [label="chi_home_plan_pkg\nthe Home's choices"];
  chk  [label="chi_flow_check"];
  home [label="chi_test_home"];
  rn   [label="chi_rn_adapter"];
  tl   [label="tests/formal_tl\nproofs", shape=box, style="rounded,dashed", fillcolor=white];
  yaml -> gen -> pkg;
  pkg -> fsm; pkg -> plan; pkg -> rn [label="refusals"];
  fsm -> chk [label="checking"]; plan -> home [label="stimulus"];
  fsm -> tl; plan -> tl;
}
```

## The table

`tables/chi_flows.yaml` holds the rules for the implemented subset, as
identifiers and permitted or forbidden combinations only: the non-coherent
reads and writes, and the first-cut coherent subset (coherent reads, the
Dataless requests, the CopyBacks, the non-forwarding snoops). Each section
cites the part of IHI0050H it encodes:

| Section | Encodes | Spec |
|---|---|---|
| `classes` | the messages a read, write, Dataless request or CopyBack may carry | B2.3.1, B2.3.2.1, B2.3.2.3, B2.3.5, B2.10 |
| `comp_ack` | the requests that must, and must not, use CompAck | B2.7.3 Table B2.8 |
| `copyback_comp_needs_cah` | the CopyBacks a Home may answer with Comp (no data) only when CAH = 1 | B2.3.2.3, B2.8.8.1 Table B2.13 |
| `order` | permitted Order values, RN→HN and HN→SN | B2.7.5 Table B2.9 |
| `choices` | when DMT, separate responses and DWT are forbidden | B2.3.1.2, B2.3.2.1, Table B2.6 |
| `shapes` | the ten flow shapes, and the coverage goal | B2.3.1.2, B2.3.2.1, B2.3.2.3, B2.3.5 |
| `resperr` | permitted RespErr per (request, message) | B9 Tables B9.2, B9.3, B9.5, B9.7, B9.8 |
| `write_data` | Full-write BE (CopyBacks included); who may send WriteDataCancel | B2.9.3.1, B13.10 |
| `to_subordinate` | the requests a Home may send an SN | B1.6 |
| `exclusive` | the requests that may be Exclusive | B13.10.27 |
| `snoops` | the snoops covered; the responses that may answer them; the snoops never answered with data; snoop RespErr; SnpRespData BE | B4.3, B4.5.2, Table B4.49, Table B9.15, B2.9.3.3 |

Two request fields share a bit with another field, and the automaton reads
the right one: Excl is CAH on a CopyBack (B13.10.27, B13.10.28), and DoDWT is
SnpAttr except on a Home's WriteNoSnp to a Subordinate (B13.10.24).

After editing it, regenerate with `python3 tables/gen_flow_tables.py`.
`dfm run tables-check` (in CI) fails if the checked-in package is stale. The
generator also rejects inconsistent tables, such as two shapes with one key,
or EXOK permitted for a request that cannot be Exclusive (B6.3.1).

## The generated package

{sv:package}`chi_flow_tables_pkg` turns each table into a pure function:
{sv:func}`chi_ft_class`, {sv:func}`chi_ft_rsp_ok`, {sv:func}`chi_ft_dat_ok`,
{sv:func}`chi_ft_order_ok`, {sv:func}`chi_ft_dmt_ok`,
{sv:func}`chi_ft_sep_ok`, {sv:func}`chi_ft_dwt_ok`, {sv:func}`chi_ft_shape`,
{sv:func}`chi_ft_resperr_rsp_ok`, {sv:func}`chi_ft_resperr_dat_ok`,
{sv:func}`chi_ft_full_be`, {sv:func}`chi_ft_cancel_ok`,
{sv:func}`chi_ft_to_sn_ok`, {sv:func}`chi_ft_excl_ok`,
{sv:func}`chi_ft_ack_required`, {sv:func}`chi_ft_ack_forbidden`,
{sv:func}`chi_ft_cb_comp_ok`, and for snoops {sv:func}`chi_ft_snp_known`,
{sv:func}`chi_ft_snp_rsp_ok`, {sv:func}`chi_ft_snp_dat_ok`,
{sv:func}`chi_ft_snp_resperr_rsp_ok`, {sv:func}`chi_ft_snp_resperr_dat_ok`
and {sv:func}`chi_ft_snp_full_be`. The flow shapes are the enum
{sv:type}`chi_ft_shape_e`.

## The flow automaton

{sv:package}`chi_flow_fsm_pkg` holds everything the checker checks about
**one** transaction, as pure functions over a packed state:

```systemverilog
chi_ff_state_t s = chi_ff_start(r);   // the request (chi_ff_req_t)
s = chi_ff_step(s, m);                // each response or data message (chi_ff_msg_t)
if (s.why != '0) ...                  // violations of the last call, one bit per chi_ff_reason_e
if (s.done) ... s.shape ...           // completion, and the flow shape taken
```

A snoop has an automaton of its own, from the snoop to its answer:

```systemverilog
chi_fs_state_t s = chi_fs_start(q);   // the snoop (chi_fs_snp_t)
s = chi_fs_step(s, m);                // each SnpResp or SnpRespData* packet (chi_ff_msg_t)
```

It is synthesizable and 2-state clean (no queues, strings or classes), so
the same functions run in simulation inside {sv:class}`chi_flow_check`, are
proven by fw-hdl's formal SVUnit flow, and could be instantiated as an RTL
monitor. Each violation is one {sv:type}`chi_ff_reason_e`, which the checker
maps to its rule.

{sv:package}`chi_home_plan_pkg` does the same for the test Home. A policy
draw ({sv:type}`chi_hp_draw_t`) becomes a plan ({sv:type}`chi_hp_plan_t`)
through {sv:func}`chi_hp_plan`, and every field value the Home sends comes
from one of its functions. The Home's tasks only carry the plan out.

## How it is verified

| Method | What it shows | Report |
|---|---|---|
| **Transaction-level proofs** (`dfm run fv-tl`) | 13 properties of the automaton over every request and every 8-message sequence, plus 34 covers that keep them non-vacuous; the Home's plan composed with the automaton on both links (4 properties, 11 covers). 8 messages is proven to be a completeness threshold | {doc}`/tl-formal-findings` |
| **Checker teeth** (`l2_checker_teeth`, 30 tests) | one planted fault per rule, each reported under the right rule; matrix tests against an independent transcription of the spec (`tests/oracle`) | |
| **Table-cell mutation** (`tables/table_teeth.py`) | 350 mutants of the YAML; 348 killed by an L2 suite, 2 expected survivors with reasons | {doc}`/table-teeth-report` |
| **Mutation judged by the proofs** (`--formal`) | the same mutants, judged by the transaction-level proofs instead | {doc}`/table-teeth-formal-report` |

The proofs found six gaps in the checker that the teeth tests, the L2 suites
and table mutation had all missed, and proving the Home found three more,
plus three Home bugs. Each is fixed and has a teeth test.

## Coherence rules

`tables/chi_coh_rules.yaml` holds what the spec **permits** a caching
Requester (RN-F) to do, for the first-cut coherent subset: ReadNoSnp,
ReadOnce, ReadClean, ReadShared, ReadUnique; CleanUnique, MakeUnique, Evict,
CleanShared, CleanInvalid, MakeInvalid; WriteBackFull, WriteCleanFull,
WriteEvictFull, and the Non-CopyBack writes; SnpOnce, SnpClean, SnpShared,
SnpUnique, SnpCleanShared, SnpCleanInvalid, SnpMakeInvalid. Every cache state
(I, SC, UC, UCE, UD, UDP, SD) is transcribed. MTE and Exclusive variants are
left out.

| Section | Spec | Says |
|---|---|---|
| `responses` | B4.5 Tables B4.27, B4.28, B4.30, B4.31, B4.33, B4.35 | each response's kind and Resp encoding, and for snoop responses the states it may report |
| `requests` | B4.7.1 Table B4.38, B4.7.2 Table B4.43 | the states a request may be sent from (expected, permitted), and per state at completion the completions and the state they leave |
| `copyback` | B4.7.3 Table B4.44, B4.11.1 | per state when the data or CompAck is sent: the CopyBackWriteData (after CompDBIDResp) or CompAck (after Comp), and the state after |
| `snoops` | B4.8.1 Tables B4.46–B4.49, B4.9, B4.10 | per (state, RetToSrc): the responses and the final expected and permitted states; rows DoNotGoToSD forbids |
| `snoop_fields` | B4.9, B13.10.36 | the snoops whose RetToSrc must be 0, and whose DoNotGoToSD must be 1 |
| `invalidating`, `home_snoops`, `back_invalidate` | B4.4.1, B4.4.2 Table B4.26, B4.7.1.1.3 | the snoops that invalidate; per request, the non-forwarding snoops a Home may send for it (Table B4.26 with its substitutions; forwarding snoops become their non-forwarding types); the snoops a Home may send with no request |
| `silent` | B4.6 Tables B4.36, B4.37 | the state changes a cache may make without a transaction, and why |

It holds no decisions: what a particular RN-F or Home chooses among the
permitted options (which snoop, to whom, which grant) is that implementation's plan, proven against these rules.

`tables/gen_coh_rules.py` generates {sv:package}`chi_coh_rules_pkg`, pure
2-state functions in the same subset as the flow tables:

| Function | True when |
|---|---|
| `chi_coh_req_ok(op, s)`, `chi_coh_req_expected(op, s)` | `op` may be sent with the line in `s` |
| `chi_coh_cmp_ok(op, s, k, resp, fin)` | `op`'s completion of kind `k` with this Resp, arriving with the line in `s`, may leave it in `fin` |
| `chi_coh_cb_ok(op, s, k, resp, fin)` | a CopyBack may send this CopyBackWriteData or CompAck with the line in `s`, leaving it in `fin` |
| `chi_coh_snp_ok(op, s, ret, dngsd, k, resp, fin)` | a snoopee in `s` may answer this snoop with this response, leaving the line in `fin` |
| `chi_coh_snp_fields_ok(op, ret, dngsd)` | a Home may send this snoop with these RetToSrc and DoNotGoToSD |
| `chi_coh_snp_invalidating(op)` | the snoop must leave the snoopee Invalid; it must reach every other copy (B4.4.1) |
| `chi_coh_home_snp_ok(rq, op)` | a Home may send this snoop for request `rq` |
| `chi_coh_home_binv_ok(op)` | a Home may send this snoop with no request (snoop-filter or cache eviction) |
| `chi_coh_silent_ok(a, s, fin)` | a cache may move from `s` to `fin` silently, for reason `a` |

`chi_coh_kind_rsp` and `chi_coh_kind_dat` give a message's kind from its
opcode. The generator rejects unknown states and responses, a response in
the wrong column, and a snoopee row whose final state its response cannot
report (B4.5 Tables B4.31 and B4.33 against B4.8). It also rejects a
non-invalidating snoop for a request whose every completion leaves the
Requester Unique (B4.4.1), and a non-invalidating back-invalidation. `dfm run tables-check`
fails when the checked-in package is stale. The `coh_rules` unit tests
(run with `l2_checker_teeth`) spot-check rows written straight from the spec,
and check two B4.9 rules over every state: a Dirty line answers with data
(except to SnpMakeInvalid), and a Shared Clean line answers without data when
RetToSrc is 0.
