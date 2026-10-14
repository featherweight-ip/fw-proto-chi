# Getting started

## Fetch the dependencies

The kit is an [IVPM](https://github.com/fvutils/ivpm) project. One command
fetches fw-hdl, the dv-flow libraries, SVUnit, the simulators and formal tools
into `packages/`, and builds a Python environment in `packages/python`:

```bash
ivpm update
source packages/packages.envrc     # or let direnv load .envrc
```

The `use` dependency set is all a consumer of the kit needs: fw-hdl. The
default `dev` set adds the tools, the test and formal libraries, and the
reference kits.

```{note}
fw-hdl's dfm plugin (`packages/fw-hdl/python`) must be installed in
`packages/python`, or `project.dv` does not load:
`packages/python/bin/pip install --no-deps -e packages/fw-hdl/python`. The kit needs
fw-hdl `d5d17c1` or later (`fw_socket`/`fw_mirror`, `fw_root` restart; see
{doc}`fw-hdl-changes`).
```

## Run the suites and the proofs

Everything runs through [dv-flow](https://github.com/dv-flow/dv-flow-mgr)
(`dfm`). The project uses the methodology-neutral `project.dv` archetype, so
the verbs are the same as in every other project built that way.
{doc}`build-targets` documents every target.

| Command | What it does | Time |
|---|---|---|
| `dfm run tests` | every SVUnit suite × view (`tlm`, `xtor`) | minutes |
| `dfm run smoke` | `l1_basic` and `l2_rn_sn` in both views (CI) | |
| `dfm run lint-rtl` | Verilator lint of the synthesizable code, zero findings, no baseline | |
| `dfm run tables-check` | `src/gen/` is exactly what `tables/` generates | seconds |
| `dfm run fv` | BMC of the link layer back to back (depth 30) | |
| `dfm run fv-prove` | k-induction of the control and credit properties | |
| `dfm run fv-cover` | reachability: link up, traffic, LCrdReturn, deactivation, re-activation | |
| `dfm run fv-teeth` | planted-bug check: every mutant must be caught | |
| `dfm run fv-sizing` | credit sizing: the smallest receive depth for full rate | |
| `dfm run fv-tl` | transaction-level proofs of the flow and snoop automata and the Home | ~3 min |
| `python3 tables/table_teeth.py` | table-cell mutation: each mutant must fail an L2 suite | ~50 min |
| `ci/run.sh` | what CI runs (`CI_SKIP_BOOTSTRAP=1` reuses `packages/`) | |

After editing `tables/chi_flows.yaml`, regenerate the checked-in package:

```bash
python3 tables/gen_flow_tables.py
```

## Use the kit from another project

Import the dfm package `fw.proto.chi` and take only the layers you need. The
exports keep the fw-hdl-free parts separate (see {doc}`build-targets`):

| Export | Contents | Needs fw-hdl |
|---|---|---|
| `types` | {sv:package}`chi_types_pkg` | no |
| `flow-tables`, `flow-fsm` | the generated tables, the flow automaton, the Home plan | no |
| `cores`, `checker` | link-layer cores; pin checkers | no |
| `xtor-sv` | the transactor interface, node and wrappers | no |
| `class` | {sv:package}`fw_proto_chi_pkg` | yes |
| `xtor-class` | {sv:package}`fw_proto_chi_xtor_pkg` (bridges) | yes |

```yaml
package:
  name: my.project
  imports:
  - fw.proto.chi
  tasks:
  - name: rtl
    uses: std.FileSet
    needs: [fw.proto.chi.class, fw.proto.chi.xtor-class]
```

## Build these docs

The `docs` dependency set fetches what the docs build needs and nothing else:
fw-hdl and the dv-flow packages as sources, and the Sphinx extensions. It
fetches no EDA tools. A full `dev` checkout already has all of it.

```bash
ivpm update -d docs                                  # or the dev set
packages/python/bin/pip install --no-deps packages/fw-hdl/python
make -C docs html SPHINXBUILD=../packages/python/bin/sphinx-build
#  -> docs/_build/html/index.html; add SPHINXOPTS="-E -W" for a full, strict rebuild
```

The API reference is generated from the SystemVerilog sources by
[sphinx-systemverilog](https://github.com/fvutils/sphinx-systemverilog), and
the build-targets page from `flow.yaml` by
[sphinx-dv-flow](https://github.com/dv-flow/sphinx-dv-flow). Diagrams need
Graphviz (`dot`) on `PATH`.

The docs are published to `dvkit.org/featherweight-ip/fw-proto-chi/` by
`.forgejo/workflows/docs.yml`. It builds with `-W`, checks the result and
uploads it as an artifact; dvkit.org deploys it from a successful run on
`main`. Nothing in this repo deploys to a site.
