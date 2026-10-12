# sphinx-systemverilog: defects and features found documenting fw-proto-chi

Status: findings from building `docs/` for this kit with sphinx-systemverilog
0.6.1 (2026-10-12). This is a proposal for the extension, not part of the
published docs (it is in `exclude_patterns`).

fw-proto-chi is a useful test case for the extension. It has every layer:
packages full of enums and packed structs, generated pure-function packages,
fw-hdl class components wired by macros, synthesizable RTL with generate
blocks, an SV interface with a task API, and doc comments written as plain
`//` prose that cites a design document and a specification. Most of what
the docs need worked out of the box. Everything below is either a defect,
or a gap the docs currently cover with local code in `docs/_ext/chi_docs.py`.
Each item names its local workaround, so the workaround can be deleted when
the item lands.

## What worked well

- `sv_build_units` with fw-hdl parsed alongside: 1637 objects, cross-package
  types resolved, and signatures link to their types.
- `:show-used-by:` and `sv:instance-tree` on the transactors are excellent:
  elaborated widths per channel (`FLIT_W=141/71/98/389`), generate-path
  names (`g_tx_req.u_tx`), no hand-maintenance. The tree of `chi_rn_xtor` is
  the best picture of the transactor in the whole doc set.
- Ports declared through macros (`` `CHI_TX_PINS(TXREQ, W) ``) come out as
  real, spec-named ports.
- The `sv-autodoc-process-doc` and `sv-autodoc-skip-member` events made
  every workaround below possible without forking the extension.
- The `auto` dialect turned 4,500 lines of plain `//` prose, with bullet
  lists, into readable pages with no source changes beyond one comment (D3).

## Defects

Ranked by visible damage.

### D1. Signatures sliced with byte offsets from a decoded string *(fix is a one-liner)*

`model/builder.py::_node_source` slices `sm.getSourceText(...)` (a Python
`str`) with pyslang's `range.start.offset`/`range.end.offset`, which are
**byte** offsets. Every non-ASCII character earlier in the file shifts the
slice by one per extra byte. Our files start with `// ... (design §6.1)`, so
every port and parameter on every module rendered as

```text
nput logic clock,        <- first byte lost, trailing comma gained
arameter int FLIT_W = 64
```

and the object names (`chi_link_tx_core::clock,`) went into `objects.inv`
with the comma. Fix:

```python
raw = sm.getSourceText(start.buffer).encode("utf-8")
return _normalize_ws(raw[start.offset:end.offset].decode("utf-8", "replace"))
```

`model/comments.py::_starts_buffer` has the same bug class: it compares a
byte offset with `sum(len(str))`, so first-token detection fails in any file
whose header comment is non-ASCII. Worth a test with a UTF-8 header comment.
*Workaround:* `_patch_node_source()` monkeypatches the function.

### D2. `autosvsummary :kinds: function` pulls class methods out of their classes

With `:files: class/chi_xact.svh` and `:kinds: function`, the summary listed
the package functions **and** every method of the four classes in that file
(`new`, `free`, `ticket`, `peek`, …), with no class heading. A kind filter
should apply to top-level members of the scope, and members should only ever
appear under their parent. Optionally add `:scope: package|all`.
*Workaround:* explicit `autosvfunction` per function in `reference/l2.rst`.

### D3. Plain dialect: a continuation line starting with `+`/`-` becomes a list item

```systemverilog
//   * WriteNoSnp...: DBIDResp / DBIDRespOrd
//     + Comp, or CompDBIDResp; write data to ...
//   * Poison ...
```

`+ Comp` became a nested list, and every later item nested under it. A list
marker should start an item only after a blank line, a line ending in `:`,
or another item at the same or lesser indent. A line that continues a
paragraph is text. *Workaround:* the comment was reworded
(`src/class/chi_rn_adapter.svh`).

### D4. Section banners are glued onto the next declaration

```systemverilog
// ------------------------------------------------------------------
// Field encodings
// ------------------------------------------------------------------
// RespErr (B13.10.45, Table B13.33)
typedef enum ... chi_resperr_e;
```

rendered as *"Field encodings RespErr (B13.10.45, …)"*, and
`// ---- data packetization (B2.9.4) ----` became the first words of
`chi_data_ids`'s description. 43 banner lines in `src/` have this shape, and
it is the most common way SystemVerilog code is sectioned. See F3 for the
feature. The minimum fix is to drop banners from the description.
*Workaround:* `_strip_banners()` + `_reparse()`.

### D5. Interface bodies are not documented

`autosvmodule:: chi_link_xtor_if` shows the header ports only. The
interface's tasks (`send`, `recv`: the API the bridges call), its functions
(`link_run`, `link_stop`) and its documented variables (`p`, `up_req`,
`sactive_req`) are missing. For a transactor interface the body **is** the
API. Document interface tasks, functions, variables and modports like class
members. *Workaround:* none; the guide describes `send`/`recv` in prose.

### D6. Qualifiers and type arguments lost in signatures

| Source | Rendered | Expected |
|---|---|---|
| `pure virtual task req(...)` in an interface class | `virtual task req(...)` | `pure virtual task` |
| `class chi_rn_xtor_bridge extends chi_rn_mirror_t implements chi_rn_tx_if, fw_runnable` | `class chi_rn_xtor_bridge extends fw_mirror` | `extends chi_rn_mirror_t` (linked), resolved form `fw_mirror #(chi_rn_tx_if, chi_rn_rx_if)` on hover or below, plus `implements chi_rn_tx_if, fw_runnable` |
| `virtual chi_link_xtor_if vif` | `chi_link_xtor_if vif` | `virtual chi_link_xtor_if vif` |

The `extends` case loses exactly the information that matters here: which
link shape a bridge is. The missing `implements` list loses which API a class
provides (see F5).

### D7. Aligned text in plain comments is reflowed

```systemverilog
//   RXACK rises only with TXREQ high      RXACK falls only with TXREQ low
//   TXREQ rises only with RXACK low       TXREQ falls only with RXACK high
```

came out as one run-on line. The plain parser should keep an indented block
whose lines have internal runs of 2+ spaces (a table or a diagram) as a
literal block, the way it already preserves lists.

### D8. Diagnostics are hard to read, and cannot be waived

A slang error prints as `sphinx-systemverilog (parser): in file included
from ../src/class/fw_proto_chi_pkg.sv:27:`, with the actual message on the
following lines. Under `-W` the build fails on a source issue the docs cannot
fix. Lead with the message and the real location, and add a way to downgrade
named diagnostics (`sv_parser_suppress = ["...::run"]`, or by slang code).

The one diagnostic here is a real finding: `chi_test_home` implements
`fw_runnable`, but its `run()` is not declared `virtual`. Verilator accepts
it; slang (LRM 8.26) does not.

## Features

Ranked by value for this kind of codebase (protocol kits, VIPs, RTL with
type packages).

### F1. Type bodies: enums, structs, unions, typedef targets — *highest value*

A typedef renders as `typedef chi_req_opcode_e`, with no values. For a
protocol kit the types package **is** the reference: 50 typedefs, including
the four flit structs that transcribe spec Tables B13.6–B13.9. Proposal:

- **enum**: a table of member, value and trailing-comment doc, with each
  member indexed and referenceable (`` :sv:enum:`CHI_REQ_READ_NO_SNP` ``),
  and the base type shown (`logic [6:0]`).
- **struct / union**: a field table with type, width, and for packed types
  the bit range, MSB-first. Nested anonymous structs are indented, and
  packed-union members are shown as aliases of the same bits.
- **packed layout diagram** (opt-in, `:layout:`): a bitfield strip in the
  style of WaveDrom's `reg` or `sphinxcontrib-bitfield`, so `chi_req_flit_t`
  draws as the spec's flit-layout figure.
- **one-line typedefs**: show the target in the signature with links:
  `typedef fw_socket #(chi_rn_tx_if, chi_rn_rx_if) chi_rn_socket_t`.
- Expand macros in the shown type, or show them with a hover:
  `` `CHI_LOGIC [6:0] `` → `logic [6:0]`.

*Workaround:* `_typedef_source()` pastes the source into a dropdown.

### F2. Package parameters and localparams

`localparam` declarations in packages are not indexed at all, so 28
constants in `chi_types_pkg` (widths, Resp encodings, MemAttr bits, the
default link configuration) were missing. Index them as `sv:parameter` with
type, value and trailing doc, under the package, and render struct values
(`CHI_LINK_PARAM_DEFAULT = '{node_id_w: 7, …}`) as field lists.
*Workaround:* the `chi-localparams` directive (a regex over the file).

### F3. Section banners as groups

The NaturalDocs dialect already has `Group:` and `:member-order: groups`.
Extend groups to the conventions plain code uses:

- a `// ---- Title ----` line, or a title between two dash/`=` rules, opens a
  group for the declarations after it, until the next banner;
- groups render as rubrics in package and class pages, and in
  `autosvsummary`;
- `:groups:` on `autosvsummary` selects by group name (`:groups: Field encodings`).

This turns `chi_types_pkg`'s own sectioning (Widths / REQ opcodes / Field
encodings / REQ flit / …) into the page structure, with no hand-written
`.rst`. *Workaround:* `_strip_banners()` drops them (D4); the grouping is lost.

### F4. Macro-generated members

fw-hdl's IMP macros (and UVM's `` `uvm_analysis_imp_decl ``, and every
"declare a port" macro) expand to a nested class plus a member. Today the
docs show a nested class `chi_imp_t extends fw_socket` with the macro's
plumbing (`m_imp`, redirect tasks), and a member `property chi_imp_t chi`.
Proposal:

- **Hide macro-generated nested classes by default**
  (`sv_macro_generated_classes = "hide" | "show"`); `from_macros` already
  records the origin.
- **Document the member by what it is.** Show the nested class's base type
  (`chi_rn_socket_t`) as the member's type, and say which macro declared it.
- **Show the contract the macro imposes.** The redirect calls in the
  expansion (`m_imp.NAME``_rsp(f)`) name the methods the user class must
  provide. List them on the member ("inbound calls land on `chi_rsp`,
  `chi_dat`, `chi_snp`"), and back-link from those methods ("called by
  `chi.rsp` via `` `FW_CHI_RN_SOCKET_IMP ``"). This can be derived from the
  expansion with no configuration.

*Workaround:* `_skip_member()` hides the classes; `_IMP_MACROS` is a
hand-written table of the four CHI macros.

### F5. Interface classes: implements and implemented-by

Interface classes are how fw-hdl, and modern SV in general, express APIs:
`chi_xact_if`, `chi_mon_if`, `chi_link_ctrl_if`, the four channel APIs.
Proposal:

- show `implements …` on every class (D6), linked;
- on an interface class, an **"Implemented by"** section that lists every
  implementing class, including through macros (F4) and typedef'd bases
  (`chi_rn_xtor_bridge` implements `chi_rn_tx_if` by extending
  `chi_rn_mirror_t`);
- an `sv:implementers:: chi_xact_if` directive for guide pages;
- for fw-hdl-style port/export members (`fw_port #(chi_xact_if) mem`),
  "requires `chi_xact_if`" / "provides `chi_mon_if`" badges, the same way
  UVM TLM ports get a kind badge today.

### F6. Citation and cross-reference patterns in prose

Comments here cite two documents in free text: `design §5.1` (this repo's
design doc) and `IHI0050H B14.2` (the spec). That is common in protocol and
standards code. Proposal: `sv_doc_xrefs`, a list of (regex, target) rules
applied to the text of every dialect before rendering:

```python
sv_doc_xrefs = [
    (r"design §(?P<sec>\d+(\.\d+)?)", {"doc": "fw-proto-chi-design", "section": "{sec}"}),
    (r"IHI0050H? (?P<sec>[BC]\d+(\.\d+)*)", {"abbr": "AMBA CHI Architecture Specification, Issue H"}),
]
```

A `section` target resolves the section **number** against the target
document's headings at build time, which avoids the slug-guessing the local
code does.

The bigger idea is a **citation index**: `sv:citations:: IHI0050H` builds a
table from spec section to the objects whose docs cite it ("B2.10 →
`chi_rn_adapter`, `chi_flow_check` R8, `chi_home_policy`"). For a protocol
kit that is a traceability matrix, for free, from comments that already
exist. *Workaround:* `_DESIGN_REF` / `_SPEC_REF` in `_process_doc()`, with
the section-id lookup in `_design_sections()`.

### F7. Assertions as documentation

The pin checkers' specification is their `assert` statements. Today
`tests/formal/PROPERTIES.md` maps each to its spec section by hand. Proposal:
`sv:assertions:: chi_link_checker`, a table of each immediate or concurrent
assertion, cover and assume: its label, expression, the comment above it
(with F6 citations), and the enclosing condition (`if (past_valid && …)`).
Also index labelled assertions, so `` :sv:assert:`chi_link_checker::a_flitpend_leads` ``
works. That would let `PROPERTIES.md` become generated.

### F8. Struct-valued parameters in the structure views

The instance tree shows `u_node : chi_link_node #(P=chi_link_param_t, …)`.
The type is the least useful thing to show: the reader wants the value.
When the actual expression is a named parameter, show its name
(`P=CHI_LINK_PARAM_DEFAULT`, `P=CHI_TEST_PARAM`). Otherwise show the field
values on hover or in `sv:parameter-matrix`.

### F9. A framework profile for fw-hdl, beside the UVM one

The UVM views (`uvm-tree`, `uvm-schematic`, `uvm-binding`) read
`build_phase`/`connect_phase`. fw-hdl has the same shape, with different
names: `fw_component`, `build()`/`connect()`, `fw_port`/`fw_export`/`fw_socket`/`fw_mirror`,
`.connect()`, and `` `fw_root_bind_socket(ep, u_x.u_if, bridge) `` for the
pin binding. Proposal: make the UVM reader a **profile**
(`sv_framework_profiles = ["uvm", "fw-hdl"]`) whose base classes, phase
methods, connect calls and bind macros are configuration. Then:

- `sv:component-tree:: chi_l2_env` from `build()`;
- `sv:schematic:: chi_l2_env` from `connect()` (socket ⇄ mirror edges drawn
  as one bidirectional edge);
- `sv:root-binding::` from `` `fw_root_bind_* ``, mapping each class
  endpoint to its bridge and RTL instance. This is the `xtor` view's wiring,
  which `overview.md` currently draws in ASCII by hand.

### F10. Plain-dialect inline code

Plain comments here use Markdown-style `` `name` `` for code (`` `stall` ``,
`` `mon` ``, `` `p` ``), and it renders with the backticks escaped. Under the
plain dialect, treat a single-backtick span as an inline literal, and link it
when it resolves (`sv_plain_backticks = "literal" | "xref" | "text"`).
(Doubled ``` `` ``` already means RST, which `auto` uses to pick native.)

### F11. Smaller items

- **Package targets without members.** `fw_proto_chi_pkg`'s members are
  documented across four pages, so no page renders the package and
  `` :sv:package:`fw_proto_chi_pkg` `` does not resolve. Register every
  parsed package (and module) as a target, pointing at a generated stub, or
  add `autosvpackage :no-members:` that registers the target.
  *Workaround:* a hand-written `.. sv:package::` in `reference/index.rst`.
- **`:files:` globs anchored to the project.** `src/**/*.sv*` also matched
  `packages/fw-hdl/src/std/…`, because relative patterns match a path suffix.
  Allow `./src/**` (or `^src/**`) to anchor relative to `conf.py`'s
  directory, or to a named source root.
- **Exclude by pattern.** `:exclude-members:` and `:exclude:` take exact
  names. Globs (`*_imp_t`, `m_*`) would remove the need for the skip-member
  hook in common cases. Also `sv_hide_local = True` to hide `local` members
  project-wide.
- **SVUnit awareness.** `autosvunit:: l2_rn_sn_unit_test`: the suite's
  `SVTEST(name)` blocks with the comment above each. The verification page
  hand-maintains these test lists today.
- **Generated-file banner.** `chi_flow_tables_pkg` starts with
  `// GENERATED by tables/gen_flow_tables.py ... Do not edit`. Recognize it,
  badge the package as generated, and link to the generator.

## Local workarounds, for removal

| `docs/_ext/chi_docs.py` | Replaced by |
|---|---|
| `_patch_node_source()` | D1 |
| `_strip_banners()`, `_reparse()` | D4, F3 |
| `_typedef_source()` | F1 |
| `ChiLocalparams` (`chi-localparams`) | F2 |
| `_skip_member()`, `_IMP_MACROS` | F4, F11 |
| `_DESIGN_REF`, `_SPEC_REF`, `_design_sections()` | F6 |
| explicit `autosvfunction` list in `reference/l2.rst` | D2 |
| hand `.. sv:package:: fw_proto_chi_pkg` | F11 |
