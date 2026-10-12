# Verification

How the kit is checked: simulation suites run in two views, link-layer formal
on the cores, and transaction-level formal on the flow automaton.

## Tests hold API handles; views supply the implementation

A suite is an SVUnit `*_unit_test.sv` that takes an env from
`chi_test_pkg` and uses only the API handles it holds. An env is one of:

- `chi_l1_env`: the four scripted L1 endpoints;
- `chi_l2_env`: the RN-I adapter, the test Home, the SN adapter, the memory
  model, the flow checker and an L3 `chi_to_mem`.

Every env also has link control for each link end, and a recorder of every
flit. The view is chosen by which harness is compiled in
(`tests/env/<view>/chi_l<N>_harness.sv`). See {doc}`overview` for what each
view puts behind the handles.

```systemverilog
task setup();
    svunit_ut.setup();
    chi_env_base::wait_ready();          // env built, links up
    $cast(env, chi_env_base::inst);
endtask
```

`chi_test_pkg::request_reset()` pulses the harness reset in mid-test.
`fw_root` tears the class tree down and builds a new one, the cores reset,
and {sv:interface}`chi_link_xtor_if` drops any half-done handshake.

## Suites

| Suite | Layer | Views | Tests | Covers |
|---|---|---|---|---|
| `l1_basic` | L1 | `tlm`, `xtor` | 8 | per-channel order and integrity; all channels at once; **REQ held indefinitely while RSP, DAT and SNP still flow**; full-rate DAT; every opcode encoding round-trips |
| `l0_link` | L0 via L1 | `tlm`, `xtor` | 6 | activation and deactivation races; credit starvation and recovery; LCrdReturn; reset in mid-traffic |
| `l2_rn_sn` | L2 | `tlm`, `xtor` | 15 | read-after-write over every BE shape; out-of-order completion; retry storms; every flow shape (`flow_shapes_all_seen`); DMT and DWT; ordered reads and writes; CompAck; WriteDataCancel; DERR/NDERR from the SN and from the Home; poison |
| `l2_checker_teeth` | L2 | `tlm` | 30 | one planted fault per flow-checker rule, plus matrices against an independent transcription of the spec |

```bash
dfm run tests                         # every suite, every view
dfm run tests --views tlm             # one view
```

## Link-layer formal

`tests/formal/chi_link_fv.sv` joins two components back to back: one channel
in each direction, and a TX, RX and control core per end, with the pin
checkers attached and every boundary stream free. `tests/formal/PROPERTIES.md`
lists every property with its spec section.

| Run | Shows |
|---|---|
| `dfm run fv` | BMC (depth 30) of every assertion, including **the L1 contract**: the k-th flit accepted is the k-th flit delivered, unchanged |
| `dfm run fv-prove` | k-induction, unbounded, of every control, credit, handshake and checker property. Credit conservation (`rx.outstanding == tx.credits + LCRDV + FLITV`) is what makes it close |
| `dfm run fv-cover` | link up, traffic, LCrdReturn, deactivation, re-activation are all reachable |
| `dfm run fv-teeth` | 8 of 8 planted bugs caught (corrupt a data bit, use a credit in its arrival cycle, skip an LCrdReturn, …) |
| `dfm run fv-sizing` | the smallest receive depth that sustains a flit per cycle: 5 |

Because L1 is defined as flit-identical to the wire, the per-channel
integrity proof **is** the refinement lemma between the `tlm` and `xtor`
views.

## Transaction-level formal

See {doc}`guide/flow-tables` and {doc}`tl-formal-findings`. The flow
automaton and the Home's plan are pure functions, so fw-hdl's formal SVUnit
flow proves SVUnit tests over them, with one message per step instead of one
cycle per step.

## Lint and CI

`dfm run lint-rtl` runs Verilator lint over everything synthesizable, held
to **zero** findings with no baseline; any lint-off is scoped and carries its
reason inline. `ci/run.sh`, called identically by the GitHub and Forgejo
workflows, runs `tables-check`, `lint-rtl`, `smoke`, `fv`, `fv-prove`,
`fv-cover`, `fv-teeth` and `fv-tl`.
