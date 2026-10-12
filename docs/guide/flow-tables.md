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
identifiers and permitted or forbidden combinations only. Each section cites
the part of IHI0050H it encodes:

| Section | Encodes | Spec |
|---|---|---|
| `classes` | the messages a read or a write may carry | B2.3.1.2, B2.3.2.1, B2.10 |
| `order` | permitted Order values, RN→HN and HN→SN | B2.7.5 Table B2.9 |
| `choices` | when DMT, separate responses and DWT are forbidden | B2.3.1.2, B2.3.2.1, Table B2.6 |
| `shapes` | the seven flow shapes, and the coverage goal | B2.3.1.2, B2.3.2.1 |
| `resperr` | permitted RespErr per (request, message) | B9 Tables B9.2, B9.3, B9.7, B9.8 |
| `write_data` | Full-write BE; who may send WriteDataCancel | B2.9.3.1, B13.10 |
| `to_subordinate` | the requests a Home may send an SN | B1.6 |
| `exclusive` | the requests that may be Exclusive | B13.10.27 |

After editing it, regenerate with `python3 tables/gen_flow_tables.py`.
`dfm run tables-check` (in CI) fails if the checked-in package is stale. The
generator also rejects inconsistent tables, such as two shapes with one key.

## The generated package

{sv:package}`chi_flow_tables_pkg` turns each table into a pure function:
{sv:func}`chi_ft_class`, {sv:func}`chi_ft_rsp_ok`, {sv:func}`chi_ft_dat_ok`,
{sv:func}`chi_ft_order_ok`, {sv:func}`chi_ft_dmt_ok`,
{sv:func}`chi_ft_sep_ok`, {sv:func}`chi_ft_dwt_ok`, {sv:func}`chi_ft_shape`,
{sv:func}`chi_ft_resperr_rsp_ok`, {sv:func}`chi_ft_resperr_dat_ok`,
{sv:func}`chi_ft_full_be`, {sv:func}`chi_ft_cancel_ok`,
{sv:func}`chi_ft_to_sn_ok` and {sv:func}`chi_ft_excl_ok`. The flow shapes
are the enum {sv:type}`chi_ft_shape_e`.

## The flow automaton

{sv:package}`chi_flow_fsm_pkg` holds everything the checker checks about
**one** transaction, as pure functions over a packed state:

```systemverilog
chi_ff_state_t s = chi_ff_start(r);   // the request (chi_ff_req_t)
s = chi_ff_step(s, m);                // each response or data message (chi_ff_msg_t)
if (s.why != '0) ...                  // violations of the last call, one bit per chi_ff_reason_e
if (s.done) ... s.shape ...           // completion, and the flow shape taken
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
| **Table-cell mutation** (`tables/table_teeth.py`) | 156 mutants of the YAML; 153 killed by an L2 suite, 3 expected survivors with reasons | {doc}`/table-teeth-report` |
| **Mutation judged by the proofs** (`--formal`) | the same mutants, judged by the transaction-level proofs instead | {doc}`/table-teeth-formal-report` |

The proofs found six gaps in the checker that the teeth tests, the L2 suites
and table mutation had all missed, and proving the Home found three more,
plus three Home bugs. Each is fixed and has a teeth test.
