# fw-proto-chi

A CHI protocol kit for [fw-hdl](https://github.com/featherweight-hdl/fw-hdl):
- class-level channel APIs over fw-hdl's bidirectional socket/mirror bind;
- synthesizable link-layer cores, formally proven back to back;
- signal-level transactors;
- SVUnit suites that run unchanged against a direct TLM bind and against
  real pins.

The design, plan and status are in [docs/fw-proto-chi-design.md](docs/fw-proto-chi-design.md).

## Running

```
ivpm update                 # fetch dependencies into packages/
dfm run tests               # every suite x view (tlm, xtor)
dfm run lint-rtl            # Verilator lint, held to zero findings
dfm run tables-check        # src/gen matches tables/ (after editing tables/chi_flows.yaml,
                            #   run python3 tables/gen_flow_tables.py)
python3 tables/table_teeth.py   # table-cell mutants: each must fail an L2 suite (~50 min;
                                #   -k PATTERN for a subset, --list to see them; --formal
                                #   judges them by the transaction-level proofs instead)
dfm run fv-tl               # transaction-level proofs of the flow and snoop automata and the Home (~3 min;
                            #   or python3 tests/formal_tl/run.py, which prints witnesses)
dfm run fv                  # formal BMC of the link layer
dfm run fv-prove            # k-induction (control and credit properties)
dfm run fv-cover            # reachability
dfm run fv-teeth            # planted-bug check
dfm run fv-sizing           # credit sizing (smallest DEPTH for full rate)
ci/run.sh                   # what CI runs (CI_SKIP_BOOTSTRAP=1 to reuse packages/)
```

## Layout

| Path | Contents |
|---|---|
| `src/types/` | `chi_types_pkg`: opcodes, field encodings, flit structs, link parameters |
| `tables/` | `chi_flows.yaml`: the spec's flow rules for the implemented subset, as data (message legality, Order, DMT/DWT/separate-response guards, flow shapes, RespErr, write-data rules); `gen_flow_tables.py`; `table_teeth.py` (table-cell mutation) |
| `src/flow/` | `chi_flow_fsm_pkg`: the per-transaction flow automaton (pure functions), used by the flow checker and proven in `tests/formal_tl/` |
| `src/gen/` | `chi_flow_tables_pkg`, generated from `tables/` and checked in; used by the flow checker, the test Home and the RN adapter |
| `src/class/` | `fw_proto_chi_pkg`: L1 APIs, link types, IMP macros, link config, wire packing, endpoints, monitoring; L2 (`chi_xact_if`, RN-I and SN adapters, test Home, memory model, flow checker); L3 (`chi_to_mem`). `fw_proto_chi_xtor_pkg`: bridges |
| `src/cores/` | link-layer TX, RX and control cores; pin checkers |
| `src/xtor/` | `chi_link_xtor_if`, `chi_link_node`, the RN, ICN-RN, SN and ICN-SN wrappers, and the pin monitor |
| `tests/unit/` | SVUnit suites (`l1_basic`, `l0_link`, `l2_rn_sn`, `l2_checker_teeth`) |
| `tests/env/` | the test envs (`chi_test_pkg`) and one harness body per view (`tlm`, `xtor`), instantiated per level |
| `tests/formal/` | back-to-back harness, properties (`PROPERTIES.md`), teeth |
| `tests/formal_tl/` | transaction-level proofs of the flow automaton, their runner and counterexample decoder ([findings](docs/tl-formal-findings.md)) |
| `tests/oracle/` | `chi_spec_oracle_pkg`: the flow rules transcribed independently of `tables/`, for the teeth matrices and the proofs |

## Trademarks and the specification

AMBA and CHI are trademarks of Arm Limited. This project is independent and
is not endorsed by Arm. It implements the AMBA CHI Architecture Specification
(IHI0050, Issue H), which is available from Arm.

The specification text is not part of this repository and must not be
committed (it is in `.gitignore`). Source files cite sections, for example
`IHI0050H B14.2`, and transcribe only encodings and identifiers.
