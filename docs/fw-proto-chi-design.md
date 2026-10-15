# fw-proto-chi: design, plan and opportunities

Status: P0 and P1 implemented, and P2 (the non-coherent transaction layer,
with the F3 flow tables) for the RN-I/HN-I/SN-I subset, on 2026-10-11, following the §12 recommendations. §13
has what was built, the results, and where the implementation departs from
this plan. The design text below is the 2026-10-10
proposal, with small updates marked *(implemented)*.
Scope: the CHI protocol kit (APIs, transactors, checker, tests) and the project
template it establishes. The coherent interconnect (`fw-ip-chi-ic` in the
earlier brief) is a separate repo and is out of scope here, except where the kit's
choices constrain it.

Your working notes are in `../design.md`. §11 maps each item there to a section
of this document.

---

## 0. Summary

**What we build.** A CHI kit on fw-hdl with four layers. Everything above the
link layer is a class-level API, and the same SVUnit tests run against every
implementation of those APIs:

| Layer | What it carries | Implemented by |
|---|---|---|
| L0 link | flits on pins, L-credits, LINKACTIVE, SACTIVE, SYSCO | synthesizable cores (formal-proven back-to-back) |
| L1 channel | one call per protocol flit, per channel (REQ/RSP/SNP/DAT) | a direct TLM bind, **or** the signal-level transactors (identity contract) |
| L2 transaction | `xact(rsp, req)` per CHI transaction; snoop handling; completer policy | class-layer adapters that run the CHI flows (TxnID/DBID, retry, CompAck, beats) |
| L3 std | `fw_mem_if` | a thin adapter over L2 |

**Key decisions proposed (§12 lists them for sign-off):**

fw_port
fw_export
fw_interface
fw_bidi

1. **A first-class bidirectional pair in fw-hdl: `fw_socket #(I, E)` and
   `fw_mirror #(I, E)`.** A socket *calls* `I` and *provides* `E`; a mirror calls
   `E` and provides `I`. Both name the link by the same `<I, E>`. One
   `s.connect(m)` wires both directions. Calls cost the same as `fw_port.t`
   (resolved once, at connect). An IMP macro stamps the inbound redirects, as it
   does for every other fw API. `` `fw_root_bind_socket `` and
   `` `fw_root_bind_mirror `` bind either side to a transactor bridge in one
   line. This is the "interface/mirror" from your notes, and the same mechanism
   serves L1 (flits) and L2 (transactions out, snoops in). §3.
2. **L1 is flit-granular and identical to the wire.** The signal-level transactor
   then *implements L1 exactly* (each call in is the same flit out, in per-channel
   order, never lost). That turns the TLM↔RTL refinement into an identity per
   channel, the cheapest contract there is to prove, and it lets every L1/L2 test
   run unchanged on either side of the pins. Beat assembly, DataID and CCID live in
   L2, which knows the transaction. This departs from the earlier brief, which
   put whole-line DAT messages in the channel API (§1.4, §5.1).
3. **One transaction API shared by requester and completer (`chi_xact_if`)**, the
   way `wb_proto_if.access()` is shared in fw-proto-wb. The RN adapter
   *implements* it; a memory model *implements* it behind the SN adapter.
4. **Target Issue H**, with a profile parameter for flit layout (an E.b-compatible
   profile is possible later). Width and feature properties (B16) are carried in a
   link-config object that `connect()` checks for compatibility.
5. **Tests are written against API handles only.** An env per *view* (`tlm`,
   `xtor`, later `rtl`) supplies those handles, and dfm builds the SVUnit suite once
   per view. That is your mid-review note, made structural (§7).
6. **The spec's tables become data** (flow shapes, field applicability, snoopee
   transitions, encodings). The same data drives the TLM completer's choices, the
   flow checker, coverage bins and the formal monitors (§9 F3).

**The first slice** (phases P0–P1, §10) is the template, `fw_socket`/`fw_mirror` in fw-hdl, the
types package, the L1 APIs with SVUnit loopback tests, then the link-layer cores,
transactors and their back-to-back formal proof. At the end of P1 the L1 suite
passes in both the `tlm` and `xtor` views and the cores are proven.

---

## 1. What I reviewed, and what matters from each

### 1.1 The CHI spec (IHI0050 Issue H)

I read B1–B16 and Part C. Four parallel reads covered: transaction structure and
IDs; coherence, snoops, hazards, exclusives, stash, DVM, errors; link layer and
handshake; and the appendices. Points that shape the design:

- **Channels per node** (B13.6). RN-F and RN-D: TX REQ/RSP/DAT, RX RSP/DAT/SNP.
  RN-D's SNP carries only SnpDVMOp. RN-I has the same channels minus RXSNP. SN-F
  and SN-I: RX REQ/DAT, TX RSP/DAT. The ICN side is the exact mirror. So there are
  **two link shapes**, the RN link and the SN link, and each has a mirror. That is
  what makes a bidirectional bind the natural primitive.
- **Channel independence is normative** (B13.4.1, B2.3, B4.11.1). An RN must make
  progress on inbound RSP and DAT without progress on any other channel, and on
  inbound SNP without progress on outbound REQ. Only REQ can be retried; RSP, DAT
  and SNP must always be sunk. A model or transactor that serializes channels
  through one queue or one process is non-compliant and deadlocks against a
  compliant peer.
- **Data is beat-granular on the wire** (B2.9). DataID follows the data width
  (Addr[5:4] at 128 bits, {Addr[5],0} at 256, 00 at 512). Beats may be reordered.
  Limited Data Elision (NumDat/Replicate) must be expanded by a receiver. The number
  of beats to expect depends on the original request's Size, which **only the
  transaction layer knows**. This is the basis for decision 2.
- **Correlation keys** (B2.4–B2.5). Inbound RSP and DAT are matched on TxnID (plus
  CacheLineID for multi-request), never on SrcID: data may come from the HN, the SN
  (DMT) or a peer RN-F (DCT). Write data goes to `DBIDResp.SrcID` with
  `TxnID=DBID` (under DWT that is the SN). DataPull DBIDs share the RN's RXDAT TxnID
  space. At most 1024 transactions are outstanding per requester, despite the
  12-bit field.
- **Retry** (B2.10). PCrdGrant may arrive before RetryAck. Credits are banked by
  type and are not tied to a transaction. A resend keeps every field except a
  listed few. Unused credits must be returned with PCrdReturn.
- **Ordering hazards a requester must enforce itself** (B2.7, B4.11.1):
  - never wait for Comp before sending write data;
  - never answer a snoop to a line whose read data has partly arrived until all of
    it has;
  - CopyBack-vs-snoop rules;
  - OWO CompAck ordering;
  - an ordered stream stalls behind a retried request.

  These belong in the L2 adapter, not in user code.
- **Link layer** (B14). Credit protocol facts:
  - credits are pulses on LCRDV, at most 15 per channel (per RP);
  - a credit cannot be used in the cycle it arrives;
  - FLITPEND must lead FLITV by one cycle;
  - unused credits go back as LCrdReturn flits in DEACTIVATE.

  Activation is a four-phase REQ/ACK handshake (STOP/ACT/RUN/DEACT) per direction,
  with mandatory TX/RX coordination and banned output races. All of this is cleanly
  synthesizable, and therefore provable.
- **Corrections to the earlier brief.**
  - NodeID_Width is **7–16** in Issue H (not 7–11).
  - **PAS** (3 bits) replaces NS/NSE.
  - Issue H adds multi-request (MultiReq/NumReq/CacheLineID), resource planes and
    shared credits, and Retry_Support.
  - Appendix **C4 contains no response sequences**; it is a navigation index. The
    sequences are the B2.3 flow figures, which reduce to about 20 shapes.
  - The C1 field-applicability tables are **garbled in the `.md` extraction**
    (rotated headers come out reversed and cells shift). Transcribe C1 from the PDF,
    not the Markdown.
- **Default flit widths** at N=7, RAW=44, DW=128 with no optional fields: REQ 137,
  RSP 71, SNP 94, DAT 240 bits. These sizes are fine for formal.

### 1.2 fw-hdl (`featherweight-hdl/fw-hdl`)

- The deferred-binding kernel is small and clean: `fw_port` (consumer) and
  `fw_export` (provider). Resolution happens once at connect into `port.t`.
  Port→port goes up the hierarchy and export→export goes down.
- **There is no bidirectional construct.** Every edge is one-way, and `fw_root`'s
  bind macros take one endpoint and one bridge per direction. A CHI node therefore
  needs two binds per link today, as `tl-formal-spec.md` §10 does with separate `rx`
  export and `tx` port. That is exactly the ergonomics problem to solve.
- Useful machinery already exists:
  - `fw_channel` (FIFO or rendezvous);
  - `fw_event_set` / level-sensitive waits;
  - `fw_component_param` (a param object as configuration);
  - clock domains;
  - the debug and bind-map tooling, which will need to learn about sockets and mirrors.
- The XLS examples already run **one SVUnit file at every level** by binding the
  tests to an API handle obtained from `get()` (`examples/xls/*/`). We reuse that
  shape (§7).

### 1.3 fw-proto-wb (`packages/fw-proto-wb`, the reference kit)

- Six elements per role: API class, IMP macro, transactor interface (FIFOs plus a
  blocking task API), synthesizable core, wrapper, and bridge. Plus a passive
  checker, a back-to-back sim test and a back-to-back formal proof of the cores
  (`tests/formal/PROPERTIES.md`, with a teeth check).
- Its latest layering puts the kit proper (API classes, cores, transactor
  interfaces, wrappers, checker) **fw-hdl-free**, and puts everything fw-hdl-based in
  an `spl` layer. That keeps the cores consumable by a UVM VIP and by formal. We
  keep that split: types, cores, transactor interfaces and checker are fw-hdl-free.
  The class layer (APIs, sockets and mirrors, bridges, adapters) uses fw-hdl, as you asked.
- The kit-contract idea (`formal-transactor-bridge.md` §6) is anchored on its rows
  7a/7b: a request enters unchanged and in order; a response returns unchanged and in
  order. For CHI we design L1 so that the contract is exactly that, per channel.

### 1.4 The earlier CHI brief (`psstools/pssc/docs/design/chi-fw-hdl-brief.md`)

This is a brief written on 2026-10-08 for this very repo. **What we keep:**
- the legal and naming rules (§2 there: never commit Arm text; `chi`, never `amba`;
  README boilerplate);
- the first-cut opcode subset (§4 there, updated to Issue H);
- the RN-I/SN adapters;
- the table-driven `chi_flow_check`;
- the pass-through `test_home`;
- the channel-independence test.

**What changes:**
- **Data granularity.** The brief has a whole line plus 64-bit BE per DAT message.
  Here L1 is flit-level and L2 is line-level. Reason: §1.1, data beats.
- **The bidirectional bind.** The brief has two `connect`s per node with a
  four-method `chi_chan_if` in both directions, and `$fatal` on the methods a node
  never receives. Here an `fw_socket`/`fw_mirror` pair uses typed per-direction APIs, so an RN-I link
  type that lacks SNP is a compile error rather than a runtime `$fatal`.
- **Phasing.** Signal-level transactors were the brief's optional P5. Here they are
  P1, because you want TLM and RTL from the start, and the formal story depends on
  them.
- **Issue.** The brief targets G; we have H.

### 1.5 The template project (`packages/pss-registers-up`)

The template provides:
- IVPM dep-sets: `use` / `design` / `dev` / `dev-src` / `tools` / `dev-skills`, with
  `deps: skip` on library deps and an explicit statement of what the build needs;
- a dfm project inheriting an archetype from dv-flow-libproject (`project.dv.uvm`),
  resolving imports through `packages/dv-flow-package-map.yaml`, and filling slots
  (`src-rtl`, `tests`, `smoke`, `lint-rtl`);
- a test **matrix** selected with `dfm run tests --tests <name>`;
- `ci/run.sh` called identically by GitHub and Forgejo workflows, with CTRF, JUnit
  and SARIF reports and an IVPM cache keyed on its contents;
- `hdllint.Rtl` with a baseline and waivers.

Our analogues:
- `project.dv`, the methodology-neutral archetype, which also has a `src-spl` slot;
- `hdltest.svunit` (dv-flow-libhdltest) for the suites;
- `formal.sby.*` (dv-flow-libformal) for proofs;
- `hdllint` on our own cores, held at **zero** findings with no baseline.

### 1.6 The formal and abstraction notes in fw-hdl

- **`spl-formal.md`** describes Tiers 0–4 of formal on SPL descriptions. Tier 0
  (static wait-for and suspend checks) and Tier 1 (pure methods as single queries)
  are cheap.
- **`formal-transactor-bridge.md`** describes:
  - reading A (transaction-level, our engines) and reading B (lower to RTL for stock
    tools);
  - **kit contracts** as the hinge between them.
- **`tl-formal-spec.md`** describes the `fw_spec` vocabulary (contracts, observers,
  lin-points, `fw_spec_net`) and **already sketches a CHI home node** (§10).

CHI is the vehicle these notes were waiting for. §9 lists the concrete
opportunities.

---

## 2. Layering

```
 test / user code ── holds API handles only ─────────────────────────────────┐
                                                                             │
 L3  fw_mem_if ──▶ chi_to_mem                                                │
 L2  chi_xact_if (+ snoop handler, completer policy)                         │
        RN adapter (RN-I/D/F)        test_home / HN model        SN adapter  │
 L1  RN link: fw_socket ⇄ fw_mirror #(chi_rn_tx_if, chi_rn_rx_if)            │
     SN link: fw_socket ⇄ fw_mirror #(chi_sn_tx_if, chi_sn_rx_if)            │
        └── bound directly (view "tlm") ── or ── via bridge ⇄ xtor (view "xtor")
 L0  chi_link_tx_core / chi_link_rx_core / chi_link_ctrl_core ── pins ── peer
```

- L0 is the CHI link layer. L1 and L2 are the CHI protocol layer. The network
  layer (SAM, TgtID routing) belongs to whoever plays home or interconnect; the kit
  provides only a trivial `test_home`.
- **L1 never carries link messages.** LCrdReturn flits, credits and LINKACTIVE are
  invisible above L0. Link control is a separate small API (`chi_link_ctrl_if`,
  §5.4).
- Every arrow between layers is an fw-hdl binding, so any layer can be replaced by
  a test double or a different implementation without touching its neighbours.

---

## 3. Bidirectional binding: `fw_socket` and `fw_mirror`

### 3.1 The problem

A CHI endpoint both calls and is called. An RN calls REQ, RSP and DAT outward and
is called on RSP, DAT and SNP inward; its mirror does the reverse. With today's
kernel:
- each side needs a port and an export;
- the parent wires two edges per link;
- `fw_root` needs two bridges per link.

With up to six channels and four node shapes this is verbose. It is also
error-prone: you can wire one direction and forget the other, and the mistake
surfaces as a hang. CHI's L2 has the same shape again: a user calls transactions
out, and a cache answers snoops in.

### 3.2 The construct: two classes over one pair of APIs

Two kernel classes in `fw_hdl_pkg`, parameterized identically by the API pair
`<I, E>`:

| Class | Calls (holds a port to) | Provides (implements) | Typical side |
|---|---|---|---|
| `fw_socket #(I, E)` | `I` | `E` | the node that plugs in: an RN, an SN, an L2 user |
| `fw_mirror #(I, E)` | `E` | `I` | the side it plugs into: the ICN/home, a bridge to pins, an adapter |

A socket connects to a mirror **of the same `<I, E>`**. Both sides name the link
by the same type pair, so a link has a single name and there is no
"which way round are the parameters" question.

```systemverilog
typedef class fw_mirror;

// A socket CALLS the I API and PROVIDES the E API. It connects to an
// fw_mirror #(I, E). Outbound calls go through `t`, resolved once at connect
// exactly as fw_port::t is; inbound calls land on the E imp given at
// construction (normally stamped by an IMP macro, §3.3).
class fw_socket #(type I, type E) implements fw_elaboratable, fw_dbg_bindable;
    I                t;       // outbound imp, resolved in do_connect()
    fw_port   #(I)   imp_p;   // what this side calls
    fw_export #(E)   exp_x;   // what this side provides

    function new(string name, fw_component parent, E imp = null);
        imp_p = new({name, ".i"}, parent);
        exp_x = new({name, ".e"}, parent, imp);
        // registers itself so do_connect() resolves `t`
    endfunction

    // Peer bind: one call, both directions. Only the mirror of the same
    // <I, E> is accepted, so socket-to-socket or RN-to-SN is a compile error.
    function void connect(fw_mirror #(I, E) m);
        imp_p.connect(m.exp_x);     // I calls go to the mirror's I imp
        m.imp_p.connect(exp_x);     // E calls come back to this socket
    endfunction

    // Hierarchical bind: expose this inner socket as an outer socket of the
    // same type. Port->port up; export->export down.
    function void connect_up(fw_socket #(I, E) outer);
        imp_p.connect(outer.imp_p);
        outer.exp_x.connect(exp_x);
    endfunction
endclass

// A mirror CALLS E and PROVIDES I: the flip of fw_socket #(I, E).
class fw_mirror #(type I, type E) implements fw_elaboratable, fw_dbg_bindable;
    E                t;
    fw_port   #(E)   imp_p;
    fw_export #(I)   exp_x;
    function new(string name, fw_component parent, I imp = null); ... endfunction
    function void connect(fw_socket #(I, E) s); s.connect(this); endfunction
    function void connect_up(fw_mirror #(I, E) outer); ... endfunction
endclass
```

Properties:

- **Type-checked pairing.** `connect()` accepts only the opposite class with the
  same `<I, E>`. You cannot bind two RN sides together, or an RN link to an SN link.
  Either side may initiate the bind; `m.connect(s)` and `s.connect(m)` are the
  same edge pair.
- **Zero per-call overhead.** An outbound call is `chi.t.req(f)`: one virtual
  dispatch on a handle resolved at connect. An inbound call is the imp's method. The
  binding itself adds no queues and no processes.
- **Mandatory by default.** Both halves resolve at connect. An unbound socket or
  mirror fails early, naming the endpoint and dumping the bind map (the existing
  `fw_port` diagnostics). There is no silent half-bound state.
- **Sub-objects stay ordinary.** The inner port and export are a normal `fw_port`
  and `fw_export`, so the bind map, the debug tooling and the existing connect rules
  apply unchanged. Socket and mirror are a typed pairing, not new resolution
  machinery. The bind map should still show them as one entry ("socket `rn.chi` ⇄
  mirror `home.rn[0]`") rather than two raw edges.
- **Prior art.** SystemC TLM-2.0 sockets are also a port and an export bound in one
  call. The name `mirror` follows zuspec (`bundle`/`mirror`/`monitor`) and IP-XACT
  (`mirroredInitiator`, …).
- **A natural third member** is `fw_monitor #(I, E)`: a passive tap that observes
  calls in both directions without taking part in them. It can be added later; for
  CHI it is the link tap of §5.3.

### 3.3 Providing the inbound side: IMP macros

Consistent with fw-api-kit (every API ships an IMP macro), a protocol defines one
macro per link side. Each macro stamps a subclass that is both the socket (or
mirror) and the inbound imp, and redirects each inbound method to
`<NAME>_<method>`. The kernel provides `` `FW_SOCKET_IMP_BEGIN/END `` and
`` `FW_MIRROR_IMP_BEGIN/END `` so the protocol macros stay short.

```systemverilog
// in chi_proto_macros.svh -- the RN side of the RN link
`define FW_CHI_RN_SOCKET_IMP(IMP, NAME) \
    `FW_SOCKET_IMP_BEGIN(chi_rn_tx_if, chi_rn_rx_if, IMP, NAME) \
        virtual task rsp(input chi_rsp_flit_t f); m_imp.NAME``_rsp(f); endtask \
        virtual task dat(input chi_dat_flit_t f); m_imp.NAME``_dat(f); endtask \
        virtual task snp(input chi_snp_flit_t f); m_imp.NAME``_snp(f); endtask \
    `FW_SOCKET_IMP_END(NAME)

// a component that is an RN at L1
class my_rn extends fw_component implements fw_runnable;
    `FW_CHI_RN_SOCKET_IMP(my_rn, chi);       // member `chi`, an fw_socket
    function void build(); chi = new(this); endfunction
    task run();  chi.t.req(rd_flit);  endtask            // outbound
    task chi_rsp(input chi_rsp_flit_t f); ... endtask    // inbound
    task chi_dat(input chi_dat_flit_t f); ... endtask
    task chi_snp(input chi_snp_flit_t f); ... endtask
endclass

// parent wiring: one line per link
function void connect(); rn.chi.connect(home.rn[0]); endfunction
```

### 3.4 Binding to pins: bridges and `` `fw_root_bind_socket/mirror ``

A transactor bridge **is the opposite class of the endpoint it serves**. The
bridge for an RN's socket is a mirror, and the bridge for a home's mirror is a
socket. Its inbound imp drives the endpoint's outbound flits onto the transactor
interface. Its `run()` forks **one process per inbound channel**, which pulls
flits from the transactor interface and calls `t.<chan>()`; one process per
channel is what preserves channel independence.

Two new macros cover this. As with the existing binds, the suffix names the
endpoint's kind:

```systemverilog
`fw_root_begin(chi_l1_top, u_root, clock, reset)
    `fw_root_bind_socket(rn.chi,     u_rn_xtor.u_if,  chi_rn_xtor_bridge)      // bridge is a mirror
    `fw_root_bind_mirror(home.rn[0], u_icn_xtor.u_if, chi_icn_rn_xtor_bridge)  // bridge is a socket
`fw_root_end
// each expands to:  bridge_t b = new("<ep>", this, if_path); <ep>.connect(b);
```

### 3.5 Configuration carried by the link (your "config port" need)

A CHI link has static properties both ends must agree on (B16): widths, Num_RP,
feature flags, and so on.
- Socket and mirror get an optional hook,
  `virtual function string compatible(<peer>)`, called from `connect()`.
- CHI overrides it to compare the two sides' `chi_link_cfg` objects, and fails at
  elaboration with the mismatching property named.
- A signal bridge checks its `chi_link_cfg` against the wrapper's parameters in the
  same way.

This is the general form of the notes' "interface with config port; marked as
provider or consumer". The config **provider** is whichever side owns the
parameters (a pin wrapper, or the integrator); the **consumer** checks. The UART
tx/rx example in your notes is the same pattern with runtime-settable properties.
That is left for later; CHI's properties are static.

### 3.6 Alternatives considered

| Option | Why not |
|---|---|
| Two edges per link, as today (the brief's approach) | Works, but needs two binds and two bridges per link, and a half-bound link hangs instead of failing |
| One 4-method `chi_chan_if` in both directions (the brief's Q2 bundle) | Loses static checking: the methods a node never receives become runtime `$fatal`s. Typed per-direction APIs cost nothing extra once sockets exist |
| One self-mirroring class `X #(TO, TI)` whose peer is `X #(TI, TO)` (the first draft of this doc, "fw_bidi") | Each side names the link with its parameters swapped, and the class refers to its own flipped specialization (a toolchain risk). Two classes over one `<I, E>` read better and avoid both problems |
| A socket as an `fw_export` whose imp holds a back-pointer to the caller | Hides the outbound dependency from the bind map and from formal (the wait-for graph needs both edges explicit) |
| SV `interface` with modports | Not available at class level, and not deferred-bindable |

### 3.7 Risks, and a spike to retire them first

- **R1: mutually referencing parameterized classes.** `fw_socket #(I,E)` and
  `fw_mirror #(I,E)` name each other in method signatures, which needs a forward
  `typedef class`. This is legal SV and less exotic than a self-flipped
  specialization, but it must still be confirmed on Verilator, slang and xezim.
  Fallback: a static `fw_link #(I,E)::connect(s, m)` helper with the same checking.
  *(implemented)* Retired on Verilator 5.052: the spike passes, and
  socket-to-socket and swapped-`<I, E>` binds are compile errors. xezim 0.11.1
  cannot parse fw-hdl's kernel at all (`fw_event_set.svh:4`), so it is untested
  there; slang was not tried.
- **R2: resolution order.** `t` must resolve after both chains are wired, using the
  same rule as `fw_port`. A test with nested forwarding (inner RN → wrapper
  component → parent, via `connect_up`) covers this.
- **R3: fw_root restart.** Per-test isolation in SVUnit relies on `fw_root`'s
  reset/kill path, which still prints `TODO`. Tests also need a "tree is
  elaborated" event. Both are small fw-hdl changes.
  *(implemented)* Avoided for now. Each run elaborates the env once. Every
  test leaves the links quiescent, which `teardown()` checks, and clears the
  endpoints. A ready flag that the env sets at the start of `run()` stands in
  for the "elaborated" event. Reset in mid-traffic still needs the restart
  path.

**Spike (first task of P0):** `fw_socket`, `fw_mirror` and their macros, plus an
fw-hdl test `tests/socket/` covering:
- peer bind from either side;
- hierarchical bind;
- the compile error for socket-to-socket and for mismatched `<I, E>`;
- the unbound diagnostic;
- a pin-level bind through a toy bridge.

Run it on Verilator and xezim.

---

## 4. Types and parameterization (`chi_types_pkg`, synthesizable, fw-hdl-free)

- **Enums from B13.10.18.** REQ is 7 bits (including Opcode[6]=1 combined writes,
  and atomics as a base plus a 3-bit sub-op), RSP 5 bits, SNP 5 bits, DAT 4 bits.
  Plus RespErr, the Resp helpers (PassDirty plus state), FwdState, Size, Order,
  PAS, TagOp and the cache states. All Issue H opcodes are encoded; behaviour is
  added by subset.
- **Class-level flit structs at maximum width.** `chi_req_flit_t`,
  `chi_rsp_flit_t`, `chi_snp_flit_t` and `chi_dat_flit_t` are packed, with every
  Issue H field at its widest: NodeID 16, Addr 52, Data 512, BE 64, RSVDC 32, MPAM
  15, and so on. Overlaid fields (ReturnNID/StashNID/DataTarget,
  DBID/MECID/PGroupID, …) are **named separately** in the class struct. One flit
  type then serves every configuration, and virtual-interface types never mangle by
  configuration above L0.
- **Wire packing is per configuration.** Parameterized `pack`/`unpack` functions
  in L0 map the max-width struct to the configured layout (B13.9 order, LSB first,
  zero-width optional fields). The overlay selection rules (which alias is live for
  an opcode) live in exactly one place.
- **`chi_link_cfg`** is a class mirror of the B16 properties for a link: widths,
  Num_RP_*, Shared_Credits_*, Retry_Support, Data_Check/Poison, MPAM/PBHA/MEC/MTE
  support, Limited_Data_Elision, MultiReq_Support, and the profile. A matching
  `chi_link_param` struct (localparams) parameterizes the cores. The class layer
  uses the object; the cores use the parameters; the bridge asserts that they
  agree.
- **Default test configuration:** N=7, RAW=48, DW=256, no optional fields, no RPs.
  Formal uses DW=128, which has the most beats, to exercise DataID handling.

fw-proto-wb's rule was "parameterize end to end or not at all". This design
satisfies it differently: the class layer is *not* parameterized (it uses the
max-width struct plus a config object), and the cores are parameterized end to end.
The bridge is the only place where the two meet.

---

## 5. APIs

### 5.1 L1: channel APIs and link types

One interface class per **(link, direction)**. Every method is a `task` (it may
block for credit) and takes exactly one flit:

| API | Methods | Sent by |
|---|---|---|
| `chi_rn_tx_if` | `req`, `rsp`, `dat` | RN (RN-F/D/I) → ICN |
| `chi_rn_rx_if` | `rsp`, `dat`, `snp` | ICN → RN |
| `chi_sn_rx_if` | `req`, `dat` | ICN (HN) → SN |
| `chi_sn_tx_if` | `rsp`, `dat` | SN → ICN |

```systemverilog
// <I, E> is named from the node's side: I = what the node sends, E = what it receives.
typedef fw_socket #(chi_rn_tx_if, chi_rn_rx_if) chi_rn_socket_t;   // RN side
typedef fw_mirror #(chi_rn_tx_if, chi_rn_rx_if) chi_rn_mirror_t;   // ICN side
typedef fw_socket #(chi_sn_tx_if, chi_sn_rx_if) chi_sn_socket_t;   // SN side
typedef fw_mirror #(chi_sn_tx_if, chi_sn_rx_if) chi_sn_mirror_t;   // ICN side
```

IMP macros: `FW_CHI_RN_SOCKET_IMP`, `FW_CHI_RN_MIRROR_IMP`, `FW_CHI_SN_SOCKET_IMP`
and `FW_CHI_SN_MIRROR_IMP`.

- **RN-I has no RXSNP.** It uses `chi_rn_socket_t` with `snp()` asserting. The
  alternative is a third shape, `chi_rni_rx_if` without `snp`. I recommend one RN
  shape, because the pin-level RN transactor is the same module with the SNP channel
  parameterized out. The checker flags SNP traffic to an RN-I.
- **Semantics (the L1 contract).**
  - A call returns when the flit has been accepted by the other side (TLM) or has
    been credited and sent (pins).
  - Per channel, flits are delivered in call order, unchanged, never dropped or
    duplicated.
  - Channels are independent: a call on one channel never waits on another
    channel's progress, in either implementation.
  - An inbound imp must not block indefinitely on RSP or DAT (B13.4.1). It may
    block briefly; at pin level that is credit withholding.

### 5.2 L2: transactions, snoops, completer policy

```systemverilog
// One CHI transaction, start to finish. Outputs first. Shared by both roles:
// the RN adapter IMPLEMENTS it (callers issue transactions); a memory/target
// model IMPLEMENTS it behind the SN adapter (the adapter asks it for results).
interface class chi_xact_if;
    pure virtual task xact(output chi_xact_rsp_t rsp, input chi_xact_req_t req);
endclass
```

- **`chi_xact_req_t`.** The fields are:
  - opcode, addr, size;
  - attributes: MemAttr, SnpAttr, Order, ExpCompAck, Excl, LPID, PAS, QoS,
    LikelyShared, …;
  - a 64-byte line of data plus a 64-bit BE;
  - per-call **flow knobs**: use NCBWrDataCompAck, cancel the write, and similar.
- **`chi_xact_rsp_t`.** The fields are:
  - line data;
  - the final Resp/state;
  - RespErr, aggregated per the B9 rules;
  - EXOK;
  - per-64-bit poison;
  - an optional TagMatch/Persist outcome;
  - for checking, the list of flits exchanged.
- **Concurrency.** Many `xact` calls may be in flight from many processes, and each
  blocks only on its own transaction. The adapter bounds outstanding transactions
  (a parameter, ≤1024).
- **Atomics** use the same call: the opcode selects the atomic, the data carries
  the operands, and the response carries the returned value.

**Snoops (RN-F).**

```systemverilog
// The RN-F's inbound transaction-level API. Called once per snoop, after the
// adapter has applied the B4.11.1 hazard rules (e.g. waited for all data of a
// pending same-line read). The handler decides; the adapter formats and sends.
interface class chi_snp_handler_if;
    pure virtual task snoop(output chi_snp_result_t res,
                            input  chi_snp_req_t    req,
                            input  chi_line_ctx_t   ctx);
endclass

typedef fw_socket #(chi_xact_if, chi_snp_handler_if) chi_rnf_socket_t;  // user side
typedef fw_mirror #(chi_xact_if, chi_snp_handler_if) chi_rnf_mirror_t;  // RN-F adapter side
```

- The user of an RN-F holds a socket: it **calls** transactions and **provides**
  snoop handling. The RN-F adapter holds the matching mirror. This is your interface/mirror again, at L2.
- `chi_snp_result_t` carries:
  - final state;
  - response kind (SnpResp / SnpRespData / Ptl / Fwded variants);
  - Resp, PassDirty, FwdState;
  - data and BE;
  - DataPull;
  - RespErr and poison.

  The adapter **validates the result against the B4.8 snoopee relation** before
  sending. That relation is the table data in §9 F3.
- A default handler, `chi_snp_default`, answers from a simple line-state store. It
  is the seed of the reference cache in `fw-ip-chi-ic`. DVM gets its own
  `chi_dvm_handler_if` later. RN-D implements only that one, and RN-I implements
  neither.

**As built (K.07, for fw-ic-chi P1.09).** `chi_rnf_adapter` extends
`chi_rn_adapter`, and the snoop side is narrower than the plan above:

- `chi_snp_handler_if` has `snoop(output res, input req)` (no `ctx`) and
  `read_data_first(addr, txn_id)`. The adapter has a plain `fw_port` `snp`
  for the handler, not a socket/mirror pair.
- **The B4.11.1 hazards are the handler's, not the adapter's.** Each snoop
  goes to the handler as it arrives, in a process of its own, and the handler
  may block. The adapter calls `read_data_first()` when a read's first data
  packet is in. A cache knows its lines, so it is in the better position to
  hold a snoop. `chi_snp_default` holds a snoop to a line whose read is part
  way in until `set_line()`.
- `chi_snp_result_t` is `{from, fin, data, resp, line}`: SnpResp or
  SnpRespData with the whole line. There are no Ptl, Fwded or DataPull
  variants, and no RespErr or poison. The adapter checks
  `(from, response, fin)` with `chi_coh_snp_ok` and does not send an answer
  that fails; it counts it in `n_errors` instead.
- Requests add ReadShared, ReadClean, ReadUnique, the dataless requests and
  the CopyBacks (`chi_is_coh_read`, `chi_is_dataless`, `chi_is_copyback`).
  Two request flags let a cache act on its own decisions:
  - `defer_ack` makes `xact()` return before the CompAck, which the caller
    sends with `comp_ack(rsp)`.
  - `defer_cb` makes a CopyBack return at CompDBIDResp, and the caller sends
    the data with `cb_data(rsp, req, resp)`.

  `cb_resp` is the CopyBack data's Resp. The response gives `ack_tgt` and
  `ack_txn` for the deferred message.

**Completer policy (SN adapter, test home).**
- The *results* come from `chi_xact_if`.
- The *flow shape* comes from a randomizable `chi_completer_policy` object:
  - accept or RetryAck, and which PCrdType;
  - CompDBIDResp vs DBIDResp + Comp;
  - CompData vs RespSepData + DataSepResp;
  - ReadReceipt;
  - DBIDRespOrd;
  - response delays;
  - error injection.

  The policy only chooses among shapes the flow table permits, so it cannot produce
  an illegal flow.

### 5.3 Monitor

- `chi_mon_if::observe(input chi_msg_t m)` is a **function**: one record per flit
  crossing a link, carrying the link id, direction, channel, the flit and the time.
- Publishers: the TLM link taps (a small `chi_l1_tap` that can sit in any L1 bind)
  and the pin-level monitor transactor. Subscribers: the flow checker, the trace
  writer and coverage.
- fw ports are single-binding, so a `chi_mon_fanout` provides fan-out. That is a
  candidate for a general `fw_broadcast #(IF)` in fw-hdl.

### 5.4 Link control

`chi_link_ctrl_if` exposes:
- `activate()`, `deactivate()` (tasks);
- `state()` (function; STOP/ACT/RUN/DEACT per direction);
- `set_sactive()`;
- `sysco_connect()` and `sysco_disconnect()` for RN-F/RN-D.

In the `tlm` view it is a trivial model that is always in RUN. In the `xtor` view
it drives the L0 control core. By default the transactor activates on reset exit,
so most tests never touch it.

### 5.5 L3

`chi_to_mem` provides `fw_mem_if` over `chi_xact_if`. Reads are ReadNoSnp or
ReadOnce, writes are WriteNoSnp* or WriteUnique*, chosen by an adapter attribute.
The brief's open Q4 still stands: `fw_mem_if` has no AMO or CMO.

---

## 6. Signal-level transactors (L0 ↔ L1)

### 6.1 Decomposition: three generic cores

Every CHI channel in one direction is the same machine with a different flit
width. So the protocol logic is three synthesizable cores, written and proven once:

| Core | Job |
|---|---|
| `chi_link_tx_core #(FLIT_W, NUM_RP, SHARED)` | Ready/valid flit stream in → FLITPEND/FLITV/FLIT out. Tracks credits (registered, so a credit is never used in its arrival cycle), sends LCrdReturn in DEACT, sends RP and shared-credit selection |
| `chi_link_rx_core #(FLIT_W, NUM_RP, SHARED, MAX_CRD)` | Pins in → ready/valid flit stream out. Issues credits against its own buffer space, consumes LCrdReturn silently, accepts flits in RUN and DEACT |
| `chi_link_ctrl_core` | One TX and one RX LINKACTIVE four-phase FSM per interface: TX/RX coordination per B14.6, no banned output races. Plus SACTIVE and, optionally, SYSCO |

On top of those, `chi_<shape>_pack/unpack` (from §4) sits between the class-width
flit and the wire layout.

### 6.2 Four wrappers plus a monitor

| Wrapper | TX cores | RX cores | Used as |
|---|---|---|---|
| `chi_rn_xtor` | REQ, RSP, DAT | RSP, DAT, SNP (SNP optional) | an RN (RN-F/D/I) driving a real ICN, or the RN side of a back-to-back test |
| `chi_icn_rn_xtor` | RSP, DAT, SNP | REQ, RSP, DAT | an ICN/home facing a real RN |
| `chi_sn_xtor` | RSP, DAT | REQ, DAT | a memory facing a real HN |
| `chi_icn_sn_xtor` | REQ, DAT | RSP, DAT | an HN facing a real SN |
| `chi_link_mon_xtor` | – | taps both directions | passive monitor → `chi_mon_if` |

- Each wrapper = transactor interface (`u_if`: FIFOs plus per-channel blocking
  tasks) + one core per channel + a control core.
- Port lists follow the spec's pin names (`TXREQFLITPEND`, …, `RXSNPLCRDV`,
  `TXLINKACTIVEREQ`, …) through `CHI_*_PORT` / `CHI_*_WIRES` / `CHI_*_CONNECT`
  macros, as fw-proto-wb does.
- **Each wrapper's bridge is the opposite class of the endpoint it serves**
  (§3.4). So `chi_rn_xtor_bridge` is a `chi_rn_mirror_t`: from the class side, the
  pins look like an ICN. `chi_icn_rn_xtor_bridge` is a `chi_rn_socket_t`: the pins
  look like an RN.

### 6.3 What the transactor does, and what it deliberately does not do

The transactor **does** everything below the protocol layer:
- credits;
- activation and deactivation;
- FLITPEND;
- LCrdReturn;
- SACTIVE asserted while any flit is queued or a user-declared transaction is open;
- interface parity and DataCheck generation when enabled;
- LDE expansion on receive when Limited_Data_Elision is on. This is the one place
  L0 touches content: an elided beat is restored to a full flit, so that L1 stays
  "one flit per beat".

It **does not**:
- track transactions;
- allocate IDs;
- reorder anything.

That is what keeps its contract an identity and its proof small.

### 6.4 Protocol checkers

- **`chi_link_checker`**: passive, pins only, two layers as in fw-proto-wb
  (immediate synthesizable asserts plus `ifdef` concurrent SVA). It covers:
  - reset values;
  - credit range and use;
  - FLITPEND leading FLITV;
  - FLITV and LCRDV only while ACK is high;
  - the legal REQ/ACK transition sequence;
  - LCrdReturn with TxnID 0;
  - DEACT drains to zero credits;
  - SACTIVE and SYSCO handshakes;
  - broadcast-signal sanity.

  This is the list from the link-layer review (B14/B15), about 30 properties.
- **`chi_flow_check`**: class level, subscribing to `chi_mon_if`, table-driven
  (§9 F3). It follows each transaction by (requester, TxnID) and (completer, DBID).
  Its rules are the brief's §5.6 list plus field applicability (C1), Resp legality
  (B13.10.46) and the RespErr mixing rules (B9). It is written in a restricted,
  bounded subset so that it can also be lowered for formal (F6).

---

## 7. Testing

### 7.1 Tests hold API handles; views supply the implementation

Your note — *"as long as the unit tests have the transactor APIs, it doesn't matter
what implements them"* — becomes the structure:

- A test is an SVUnit `*_unit_test.sv` that obtains a **`chi_env`** handle and uses
  only APIs from it:
  - L1 link endpoints, user side;
  - L2 `chi_xact_if` / `chi_rnf_socket_t` handles;
  - link control;
  - the flow checker's verdict.
- `chi_env` is an abstract fw-hdl component. Each **view** is a concrete env
  compiled into the image:

| View | Behind the handles |
|---|---|
| `tlm` | L1 endpoints bound directly (socket to mirror), with a tap in each bind |
| `xtor` | each L1 bind goes through a bridge → the pin-level wrapper → pins → the mirror wrapper → bridge. The link checker sits on the pins and the pin-level monitor feeds the same flow checker |
| `rtl` (later) | one side replaced by real RTL: an HLS/SPL-lowered adapter, or a third-party CHI block |

- dfm builds the suite once per view (a matrix axis `view: [tlm, xtor]`), so
  `dfm run tests --tests l1_loopback` runs both views. A test that passes in `tlm`
  and fails in `xtor` is, by construction, a transactor bug.
- **Lifecycle.**
  - The unit-test module instances a clock and an `fw_root` for the env.
  - `setup()` pulses reset (a fresh tree per test) and waits for an "elaborated"
    event (R3, §3.7).
  - `teardown()` asserts the flow checker has no open transactions and the links
    are quiescent.

### 7.2 Suites

| Suite | Layer | Representative tests |
|---|---|---|
| `l1_basic` | L1 | per-channel ordering and integrity; all channels concurrently; **REQ blocked indefinitely while RSP/DAT/SNP still flow**; max-rate DAT; every opcode encoding round-trips |
| `l0_link` (xtor only) | L0 via L1 | activation/deactivation races; credit starvation and recovery; LCrdReturn; Num_RP/shared credits (when on); reset mid-traffic |
| `l2_rn_sn` | L2 | RN-I ⇄ test_home ⇄ SN: read-after-write over every BE shape; outstanding out-of-order completion; **retry storm** (PCrdGrant before and after RetryAck); separate vs combined responses; DMT through the home's ReturnNID; WriteDataCancel; errors (DERR/NDERR/poison) |
| `l2_checker_teeth` | L2 | inject a duplicate TxnID, a missing CompAck, a wrong DBID, data to the wrong target, an illegal Resp; each must be caught |
| `l2_rnf` (K.07) | L2 | `chi_rnf_adapter` against a scripted Home: coherent reads, dataless requests, CopyBacks, deferred CompAck and CopyBack data, the default handler on every snoop × state, a snoop held while a read's data is part way in, a snoop before any read data, a CopyBack crossing a snoop, RetryAck on coherent requests. DCT is not in the first-cut subset |

### 7.3 Formal back-to-back (`tests/formal/`)

- **Harness:** `chi_link_tx_core` ⇄ `chi_link_rx_core` over pins, with control
  cores on both ends, the link checker attached, and all boundary streams free.
  sv2v (with `--exclude=Assert`), then `formal.sby.BMC`, `Cover` and, where it
  closes, `Prove` (k-induction).
- **Properties:**
  - the link checker's pin rules;
  - per-channel integrity and order (an anyconst k-th flit in equals the k-th flit
    out: fw-proto-wb's row 7, per channel);
  - credit conservation (sender credits + flits in flight + receiver free slots =
    constant);
  - bounded liveness under fairness (ACT and DEACT terminate; a queued flit is
    eventually sent in RUN).
- **Teeth checks:** corrupt one data bit; allow credit use in the arrival cycle;
  skip an LCrdReturn. Each must fail.
- A generic core is proven once and instantiated for every channel, so one proof
  covers all four channels at several widths: two or three configurations as
  parameter sweeps.

---

## 8. The project template

This repo is meant to be the template for future protocol kits. Proposed layout
and wiring, modeled on pss-registers-up and fw-proto-wb:

```
fw-proto-chi/
  README.md  LICENSE  ivpm.yaml  flow.yaml  .envrc  .gitignore
  lint-waivers.yaml                      # empty; our own code is held to zero
  ci/run.sh  ci/ivpm-cache-key.sh        # identical for both forges
  .github/workflows/ci.yml  .forgejo/workflows/ci.yml
  docs/                                  # Sphinx (MyST): user docs + this design + characterization
  tables/                                # spec-derived DATA (yaml) + generator -> src/gen/
  src/
    flow.yaml                            # exports: types, cores, xtor-sv, checker, class, files
    types/   chi_types_pkg.sv  chi_pack.svh
    cores/   chi_link_{tx,rx,ctrl}_core.sv  chi_link_checker.sv
    xtor/    chi_*_xtor_if.sv  chi_*_xtor.sv  chi_xtor_macros.svh  chi_port_macros.svh
    class/   fw_proto_chi_pkg.sv  chi_*_if.svh  chi_proto_macros.svh  chi_*_bridge.svh
             chi_rn_adapter.svh  chi_sn_adapter.svh  chi_to_mem.svh  chi_flow_check.svh ...
    gen/     (generated from tables/; checked in, regenerated by a dfm task + CI diff check)
  tests/
    flow.yaml                            # suites x views matrix (hdltest.svunit)
    env/     chi_env.svh  chi_env_tlm.svh  chi_env_xtor.svh  test_home.svh
    unit/    l1_basic_unit_test.sv  l0_link_unit_test.sv  l2_rn_sn_unit_test.sv ...
    formal/  chi_link_fv.sv  flow.yaml  PROPERTIES.md
  skills/fw-proto-chi/SKILL.md           # consumer skill, as fw-proto-wb ships
```

- **dfm.**
  - Package `fw.proto.chi`; `uses: project.dv`.
  - Fills `src-rtl` (cores + transactors), `src-spl` (class layer), `tests` (the
    SVUnit suite matrix), `smoke` (`l1_basic` and `l2_rn_sn` in both views) and
    `lint-rtl` (`hdllint.Rtl` on cores and transactors, zero baseline).
  - Plus `fv`, `fv-cover` and `docs`.
  - The kit's consumer exports (`types`, `cores`, `xtor-sv`, `checker`, `class`,
    `files`) keep fw-proto-wb's split, so a UVM VIP (`fwvip-chi`) can take
    everything below the class layer without fw-hdl.
- **IVPM.** Restructure the current `ivpm.yaml` into the template's dep-sets:
  - `use`: fw-hdl.
  - `tools`: verilator, yosys/sby, sv2v, dv-flow-mgr and libs (hdlsim, hdltest,
    formal, hdllint, project).
  - `dev` = use + tools + svunit + dev-skills.
  - `dev-src`: the libraries from git.
  - `ref`: fw-proto-wb, pss-registers-up, fw-wb-dma. These are reading material,
    not build deps; today they sit in `dev`.
- **Does project.dv need an SVUnit flavour?** The UVM archetype ships
  `project.dv.uvm.utils.*` compounds. An analogous `project.dv.svunit` (suite ×
  view matrix, Lib/TestRunner/Check wiring) would make this template much shorter,
  and would serve fw-hdl's XLS examples too. I propose adding it to
  dv-flow-libproject once the shape has settled here (Q6).
- **CI:** `ci/run.sh` runs `lint-rtl`, `smoke`, `fv` and `fv-cover`, with the
  template's report collection. Keep `tests` (the full matrix) for nightly or manual
  runs.
- **Legal hygiene, from the brief.** The spec `.md` and `.pdf` are currently
  untracked in the repo root. **Add `IHI*` to `.gitignore`** so they cannot be
  committed. The README gets the trademark boilerplate. Code cites sections
  (`// IHI0050H B14.2`) and never copies text or tables. Transcribed encodings and
  identifiers are fine.

---

## 9. Formal and abstraction opportunities

Ranked by value for cost. F1–F3 are in the first slice.

**F1. Prove the link layer, and with it the L1 contract.** (P1)
- What we prove is §7.3.
- Why it matters beyond the link: L1 is defined as flit-identical, so the proven
  per-channel integrity and order **is** the refinement lemma between the `tlm` and
  `xtor` views (`formal-transactor-bridge.md` §2, rows 7a/7b, made generic per
  channel). Any transaction-level result obtained against the TLM bind (reading A)
  then carries to the pins without further work.
- This is the cleanest TLM↔RTL boundary we can construct. That is why decision 2
  matters.

**F2. Same tests, both views, every commit.** (P1)
- Not formal, but it is the dynamic half of F1, and it is what your notes'
  "tests are still valid due to API use" asks for.
- Every L1/L2 suite runs in `tlm` and `xtor`. A divergence localizes a bug to the
  transactor.

**F3. The spec's tables as data, with four consumers.** (P0–P2)
- Transcribe into `tables/*.yaml`:
  - B13.10 encodings;
  - C1 field applicability (from the PDF);
  - the ~20 B2.3 flow shapes as small NFAs over (channel, opcode, from-role,
    to-role), guarded by Order, ExpCompAck, DoDWT, Excl and TagOp;
  - the B4.8 snoopee relation;
  - the B4.4–B4.13 requester state tables;
  - the B9 RespErr rules.
- Generate from them:
  1. the TLM completer's legal choices (stimulus);
  2. `chi_flow_check` (sim checking);
  3. covergroup bins (one per flow-shape edge and per snoop × state cell);
  4. SVA or monitor FSMs for formal.
- One artifact checks, generates and covers (`tl-formal-spec.md` §14 item 2).
- Table-cell mutation then gives a checker-teeth population for free (§14 item 1).

**F4. A formal scoreboard.** (P2–P3; your notes' "prove something via a formal
scoreboard")
- Write `chi_flow_check`'s core in a bounded, synthesizable-friendly subset: fixed
  tables, no queues of unbounded size.
- It then runs in sim as a subscriber, and in formal as a monitor on the
  back-to-back cores fed by free L1 streams.
- First target: "every flit sequence the two transactors exchange is a legal flow
  prefix", with free streams constrained only by the flow NFAs on the input side
  (assume) and checked on the output side (assert). Assume-guarantee on the same
  table.
- *Status (2026-10-12):* the bounded core exists (`src/flow/chi_flow_fsm_pkg.sv`)
  and `chi_flow_check` runs on it. It is proven at the transaction level first,
  over every request and every 8-message sequence, with fw-hdl's formal SVUnit
  flow (`tests/formal_tl`); that found six gaps in the checker. The RTL monitor
  on the cores is still to do. See [`tl-formal-findings.md`](tl-formal-findings.md).

**F5. SPL formal on the L2 adapters.** (P2+, using `spl-formal.md` tiers)
- **Tier 0, static channel independence.** Build the wait-for graph from the class
  model: every inbound RSP/DAT imp path must reach no wait on any outbound call, and
  every queue must be per (link, channel). This is the Dally/Seitz-style
  deadlock-freedom check of `tl-formal-spec.md` §14 item 4, which CHI's channel
  separation exists to make true. It is cheap, scales to any N, and catches the
  brief's bug class B11 statically.
- **Tier 1.** The TxnID allocator (uniqueness, ≤1024, reuse only after deallocating
  responses); the P-credit bank (PCrdGrant before RetryAck, typed matching, return
  of unused credits); DataID/CCID/BE computation for every Size and width. These are
  pure functions, one query each.
- **Tier 2.** Transaction-level BMC over steps: retry races, "no snoop response
  before all data of a pending same-line read" (B4.11.1), OWO CompAck ordering.
- These are first users for the lifter outside the DMA. CHI's flows are richer than
  the DMA's and better known.

**F6. Lowering an adapter to RTL, then proving it against its SPL source.** (later)
- The RN-I requester adapter is a protocol engine: ID allocation, retry, CompAck,
  beat assembly. That is real hardware in any CHI IO bridge.
- Lowering it through class-rtl/zuspec, then checking the SPL model against the
  lowered RTL with the same L2 tests (the `rtl` view) and formally (reading B), is a
  non-toy instance of the Zuspec boundary experiment.

**F7. Transaction-level properties and covergroups.** (P2; your notes'
"opportunities")
- Properties are written over `chi_msg_t` and transactions, not cycles: flow
  completeness, TraceTag propagation (B11.7), RespErr mixing, SACTIVE coverage of
  open transactions.
- Covergroups: opcode × flow shape × response variant × channel interleaving.
  Generated from F3's tables.

**F8. cocotb front end.** (later)
- The L2 API (and L1 for link tests) exposed to Python through pyhdl-if, against
  either view.
- Small, and it widens the audience. It follows fwvip-wb's cocotb pattern.

**F9. Hand-offs to the interconnect.** (fw-ip-chi-ic)
- `fw_spec_refines` ("the interconnect is a memory");
- litmus tests;
- SWMR with symmetry;
- determinism as a hyperproperty.

All need the HN-F, so they are out of scope here. The kit should make them easy:
`chi_msg_t` taps everywhere and table-driven state.

**F10. Credits as a first-class construct that formal can see.** (added
2026-10-11, in answer to "does fw-hdl benefit from a native understanding of
credits?")

*Short answer: yes,* as a std-library primitive with known semantics. It
should not change `fw_port`/`fw_export`, and L1 should keep hiding L-credits.
The value is in sizing and in deadlock analysis, both of which need to see a
credit loop *as* a credit loop.

*What fw-hdl models today.* Backpressure is implicit: a blocking task call is
a rendezvous, and `fw_channel #(T, DEPTH)` is a bounded FIFO. That is right
for function. It erases the two numbers that credit balancing is about:
- how many credits a loop has;
- how long one takes to come back.

*What makes balancing hard, and what formal can answer.*
1. **Throughput.** A channel sustains one flit per cycle only if its credits
   are at least the loop's round-trip time; this is Little's law. Too few
   credits starve bandwidth.
2. **Area.** Every credit is a buffer entry the receiver must reserve. Credits
   beyond the round trip, or beyond the worst occupancy the system can reach,
   are wasted silicon.
3. **Deadlock.** When credits are shared between dependent message classes,
   the dependency can close a cycle. CHI's separate channels, its Resource
   Planes and its typed P-credits all exist to prevent that.
4. **Fairness and QoS** across Resource Planes and shared credits.

*Measured on this kit.*
- The L1 suite moves DAT at about 0.8 flits/cycle with the default `DEPTH=4`.
- The formal sweep (`dfm run fv-sizing`) asks, for each `DEPTH`, whether one
  flit per cycle can be sustained for 12 consecutive cycles:

  | DEPTH | Full rate within 40 steps |
  |---|---|
  | 1–4 | not reachable |
  | 5–7 | reachable |

  So the cores' credit loop is exactly 5 cycles (credit registered, counted,
  flit registered, received, popped). The old default of 4 cost 20% of DAT
  bandwidth. The default is now 5: the same 128 back-to-back DAT flits take
  130 cycles instead of 161. A credit beyond 5 buys nothing.
- What it took was a cover property and a parameter sweep. A native construct
  would make that automatic for every credit loop in a design.

*Proposal* (fw-hdl, std layer):
- **`fw_credit_pool`**: a declared maximum, acquire/release, and an observable
  count. A credited variant of `fw_channel` carries a return latency, so a
  loop can be sized at TLM before any RTL exists. Loosely timed, it fits the
  quantum keeper.
- **Invariants for free.** The conservation invariant written by hand in
  `PROPERTIES.md` (promised = held + in flight + spent) is the same for every
  credit loop. It is also what made the k-induction proof close. A construct
  that knows it is a credit loop can generate it.
- **Deadlock (Tier 0, F5).** A wait on a credit pool is a wait on a named
  resource that named consumers release. That turns the wait-for graph into
  Dally/Seitz's resource-dependency graph, so a static cycle check covers
  shared credits and P-credit types and not just queues.
- **Sizing by formal.** A dfm task that sweeps a pool's size and reports:
  - the smallest size that reaches full rate (a cover, as here);
  - the largest occupancy actually reachable under stated consumer
    assumptions, for an over-provisioning check.
- **Lowering.** A credited channel lowers to credit/valid rather than
  ready/valid. That is the right handshake across registered or long paths,
  where ready cannot be pipelined without skid buffers.

*In this kit.*
- L0: *done*. The default `DEPTH` is 5, and `fv-sizing` stays as a
  regression.
- L2 (P2): model P-credits as a typed `fw_credit_pool`, and prove that the
  PCrdGrant-before-RetryAck race neither leaks nor double-spends a credit.
  That is the same conservation invariant again.

---

## 10. Phases

| Phase | Content | Done when |
|---|---|---|
| **P0** | Template (IVPM dep-sets, dfm project on `project.dv`, CI, lint, docs skeleton, README boilerplate, `.gitignore` for the spec). **`fw_socket`/`fw_mirror` spike in fw-hdl** (§3.7) and its tests. `chi_types_pkg` (all Issue H encodings, max-width flit structs). L1 APIs, link typedefs, IMP macros. `chi_env_tlm`. `l1_basic` SVUnit suite. `tables/` started with the encodings | `l1_basic` passes in `tlm`; `tests/socket` passes on Verilator and xezim; encodings spot-checked against B13.10 |
| **P1** | `pack`/`unpack`; the three link cores; four wrappers + monitor; transactor interfaces; bridges; `` `fw_root_bind_socket/mirror ``; `chi_link_checker`; `chi_env_xtor`; `l0_link` suite; formal back-to-back with PROPERTIES.md and teeth checks | `l1_basic` + `l0_link` pass in both views; `fv`/`fv-cover` pass; CI green |
| **P2** | L2: `chi_xact_if`, RN adapter (RN-I/RN-D behaviour), SN adapter, `chi_completer_policy`, `test_home` (pass-through, optional DMT via ReturnNID), `chi_to_mem`, `chi_flow_check` (table-driven), monitor fan-out; F3 flow tables; `l2_rn_sn` + teeth suites in both views | the brief's §5.7 cases pass in both views; checker teeth bite |
| **P3** | RN-F at the kit level: snoop handler API, default handler, hazard rules (B4.11.1), coherent opcode subset at the requester, `l2_rnf` suite against a scripted home | snoop × state table fully covered by the default handler; hazard tests pass |
| **P4** | Formal opportunities F4/F5 on the kit; first `rtl`-view experiment (F6) if the lowering path is ready | at least one transaction-level property proven and cross-checked in both readings |

**Opcode subset** for P2–P3: the brief's §4 first cut, updated for H (PAS instead
of NS; MultiReq off; LDE off by default but supported in L0 receive).

Deferred:
- stash (DataPull declined is compliant);
- DVM;
- MTE;
- RME/MEC;
- persistence;
- multi-request (L2; the fields are carried in L1 from day one).

---

## 11. Your notes (`../design.md`) → this document

| Note | Where |
|---|---|
| Implement TLM test models first; test back-to-back | P0: `tlm` view, `l1_basic`; P2: `test_home` back-to-back |
| API controls transactors; create transactors; tests still valid due to API use | §7.1 views; F2 |
| Scoreboard (?) is TLM; prove something via a formal scoreboard | `chi_flow_check` (§6.4); F4 |
| fw-hdl + zuspec interface/mirror: a pair of import/export APIs | `fw_socket`/`fw_mirror` (§3), at both L1 and L2. It is zuspec's signal-level `bundle`/`mirror` at the method level. Worth unifying in zuspec IR as one socket/mirror concept |
| Interface with config port; device informs interconnect; provider/consumer | §3.5: `chi_link_cfg` plus a compatibility check on connect; B16 properties and broadcast signals are CHI's instance |
| Transaction-level formal properties / covergroups | F3, F7 |
| Transactors for cocotb | F8 |
| Project structure, lint, CI | §8 |

---

## 12. Decisions I need from you

1. *(Confirmed 2026-10-11; done, see §13.)* **`fw_socket`/`fw_mirror` live in fw-hdl** (kernel, plus
   `` `fw_root_bind_socket/mirror `` and `` `FW_SOCKET/MIRROR_IMP_BEGIN/END ``)?
   (The names are settled: `fw_socket #(I,E)` provides `E`, `fw_mirror #(I,E)`
   provides `I`.) *Recommended.* It is general, and the bind map and
   debug tooling should know it. The alternative is to stage it in this repo and
   upstream it later.
2. **L1 is flit-granular** (beats, DataID, CCID visible; L2 assembles lines)?
   *Recommended* (§1.1, F1). The alternative is the brief's line-level DAT message.
3. **Issue H** encodings and flit layout, with a profile parameter reserved for E.b
   interop? *Recommended.*
4. **Names:** `chi_types_pkg` (synthesizable, fw-hdl-free) + `fw_proto_chi_pkg`
   (class layer); dfm package `fw.proto.chi`; per-direction APIs
   `chi_{rn,sn}_{tx,rx}_if`. OK?
5. **One RN link shape** (RN-I asserts on `snp`), rather than a separate RN-I shape?
   *Recommended.*
6. **Template tooling:** add a `project.dv.svunit` archetype to dv-flow-libproject
   (after P1), or keep the SVUnit wiring local to this repo?
7. **fw_root restart / "elaborated" event** (R3): OK to make those small fw-hdl
   changes as part of P0?
8. **Default test configuration:** N=7, RAW=48, DW=256 for sim; DW=128 for formal?

---

## 13. Implementation status (2026-10-12)

P0 and P1 are in place, following the §12 recommendations, and P2 for the
non-coherent RN-I/HN-I/SN-I subset (scope in §13.3).

### 13.1 What exists

| Area | Files | Notes |
|---|---|---|
| Socket/mirror | fw-hdl: `src/fw_socket.svh`, `src/fw_hdl_macros.svh`, `tests/socket/` | `fw_socket`, `fw_mirror`, `FW_SOCKET/MIRROR_IMP_BEGIN/END`, `fw_root_bind_socket/mirror`. In fw-hdl since 2026-10-11; committed as fw-hdl `d5d17c1` on 2026-10-12. Every fw-hdl change is tracked in [`fw-hdl-changes.md`](fw-hdl-changes.md) |
| Types | `src/types/chi_types_pkg.sv` | All Issue H opcodes (REQ, including the Opcode[6]=1 half and the atomics; RSP; SNP; DAT). RespErr, Resp, Order, TagOp, MemAttr. Max-width flit structs, with overlays as packed unions. `chi_link_param_t` and the wire-width and opcode-position functions. The widths reproduce the spec totals (REQ 137, SNP 94, DAT 240 at RAW=44, DW=128) |
| L1 class layer | `src/class/` | The four channel APIs, link typedefs, the four IMP macros, `chi_link_cfg` (with `mask_*`, the precise L1 contract), `chi_wire` (pack/unpack per B13.9), scripted endpoints, `chi_link_ctrl_if` with a TLM model |
| Link-layer RTL | `src/cores/` | TX, RX and control cores; `chi_link_checker` (per channel); `chi_link_ctrl_checker` (banned output races) |
| Transactors | `src/xtor/`, `src/class/chi_xtor_bridges.svh` | One unparameterized `chi_link_xtor_if`; `chi_link_node`; `chi_rn_xtor`, `chi_icn_rn_xtor`, `chi_sn_xtor`, `chi_icn_sn_xtor`; four L1 bridges plus a link-control bridge |
| Monitoring | `src/class/chi_mon.svh`, `src/xtor/chi_link_mon_xtor*.sv` | `chi_msg`, `chi_mon_if`, `chi_mon_fanout`, `chi_mon_recorder`; TLM link taps (`chi_rn_link_tap`, `chi_sn_link_tap`); the passive pin monitor `chi_link_mon_xtor` and its bridge |
| L2/L3 (P2) | `src/class/chi_xact.svh`, `chi_rn_adapter.svh`, `chi_sn_adapter.svh`, `chi_test_home.svh`, `chi_flow_check.svh`, `chi_to_mem.svh` | `chi_xact_if`; packetization helpers (DataID per Size and Data_Width, poison per 8-byte chunk); `chi_mem_model` (with injectable RespErr per line, and stored poison); the RN-I adapter (TxnID pool, retry with banked P-credits, CompAck for reads and writes, WriteDataCancel, poison); the SN adapter (DMT and DWT targets, CompDBIDResp or DBIDResp+Comp, RespErr passed back, cancels honoured); `chi_test_home`, an interconnect plus pass-through Home that routes by TgtID and picks a legal flow shape per request (DMT, DWT, separate responses, combined write response, retry), and can answer NDERR itself; `chi_flow_check` (rules R1–R13, flow-shape coverage); `chi_to_mem` (`fw_mem_if` over CHI) |
| Flow tables (F3) | `tables/chi_flows.yaml`, `tables/gen_flow_tables.py`, `src/gen/chi_flow_tables_pkg.sv` | The spec's flow rules for the implemented subset as data: message legality per request class, Order (Table B2.9), the DMT/DWT/separate-response guards (Table B2.6, B2.3.1.2, B2.3.2.1), the seven flow shapes, permitted RespErr per message (Tables B9.2, B9.3, B9.7, B9.8), Full-write BE and WriteDataCancel permission, the requests a Home may send a Subordinate (B1.6), and the requests that may be Exclusive (B13.10.27). Generated into a synthesizable package that three consumers use: the flow automaton below, and through it the checker (checking); the test Home (its legal choices); and the RN adapter (refusing what is forbidden). Coverage is the checker's per-shape count against the table's goal. `dfm run tables-check` (in CI) fails if the generated file is stale; the generator also rejects inconsistent tables (two shapes with one key). `tables/table_teeth.py` mutates one table cell at a time and requires an L2 suite to fail ([report](table-teeth-report.md)); with `--formal` the proofs judge instead ([report](table-teeth-formal-report.md)) |
| Flow automaton (F4) | `src/flow/chi_flow_fsm_pkg.sv` | Everything the checker checks about one transaction (R3–R13), as pure, synthesizable, 2-state functions over a packed state: `chi_ff_start`, `chi_ff_step`. `chi_flow_check` keeps only what relates transactions (routing by TxnID/DBID/CompAck/ReturnNID, R1, P-credits, R9) and reporting |
| The Home's decisions (F4) | `src/flow/chi_home_plan_pkg.sv` | What `chi_test_home` does with a request, and every field value it decides, as pure functions (`chi_hp_plan` and one per value); the Home's tasks only carry the plan out |
| Transaction-level proofs | `tests/formal_tl/`, `tests/oracle/chi_spec_oracle_pkg.sv` | SVUnit tests proven by fw-hdl's formal SVUnit flow over every request and every sequence of 8 messages: the tables against the independent oracle, 12 properties of what the automaton accepts and 34 covers that keep them non-vacuous; and the Home's plan composed with the automaton on both its links (4 properties, 11 covers): a correct SN makes the Home give a correct requester a correct flow. `run.py` runs them (under 3 minutes) and prints witnesses and counterexamples as message sequences. [Findings](tl-formal-findings.md) |
| RN-F (K.07) | `src/class/chi_rnf_adapter.svh`, `chi_snp_default.svh`, `chi_xact.svh` | `chi_rnf_adapter` (coherent requests, deferred CompAck/CopyBack data, snoops checked with `chi_coh_snp_ok`), `chi_snp_handler_if`, `chi_snp_default`. Built for fw-ic-chi's RN-F cache (P1.09). As built: §5.2 |
| Tests | `tests/` | `l1_basic` (8 tests), `l0_link` (6, including reset in mid-traffic), `l2_rn_sn` (15) and `l2_rnf` (10) in views `tlm` and `xtor`; `l2_checker_teeth` (30, including matrix tests judged against a second, independent transcription of the spec's Order, RespErr, cancel/BE and DMT/DWT/separate-response rules); formal harness, teeth, sizing. The test links carry Data_Poison (`chi_test_pkg::CHI_TEST_PARAM`) |
| CI | `ci/run.sh`, `ci/ivpm-cache-key.sh`, `.github/workflows/ci.yml`, `.forgejo/workflows/ci.yml` | The template's pair of workflows. `ci/run.sh` runs `tables-check`, `lint-rtl`, `smoke`, `fv`, `fv-prove`, `fv-cover`, `fv-teeth` and `fv-tl` |
| Template | `flow.yaml`, `src/flow.yaml`, `tests/**/flow.yaml` | dfm on `project.dv`: `tests`, `smoke`, `tables-check`, `lint-rtl`, `fv`, `fv-prove`, `fv-cover`, `fv-teeth`, `fv-sizing`, `fv-tl` |

### 13.2 Results

| Check | Result |
|---|---|
| `dfm run tests` | 9 of 9 cases: `l1_basic` (8/8), `l0_link` (6/6), `l2_rn_sn` (15/15) and `l2_rnf` (10/10) in `tlm` and `xtor`, plus `l2_checker_teeth` (30/30, `tlm` only because it runs no links). The socket test now lives in fw-hdl (`socket.socket`) |
| L2 flow shapes | `l2_rn_sn.flow_shapes_all_seen`: the checker classifies every completed transaction, and every shape in the table's goal is hit in both views (home CompData, home RespSepData + DataSepResp, DMT CompData, DBIDResp + Comp, CompDBIDResp, DWT). RetryAck with a matching PCrdGrant, ReadReceipt and CompAck are checked through the monitor path. `RD_DMT_SEP` (ReadNoSnpSep to the SN) is in the table but not produced yet |
| L2 P2 remainder | `dwt_writes` (every write DWT), `write_comp_ack` (CompAck after the data; DWT never chosen), `write_data_cancel` (24 cancelled writes change nothing, in every shape), `errors_from_the_sn` (DERR and NDERR on reads and writes), `errors_from_the_home` (the Home's own NDERR, no DMT, no SN access), `poison_round_trip` |
| Flow checker | Runs during every L2 test in both views with no violations. The teeth suite plants one fault per rule (R1–R13, several for R5, R8, R9, R11, R12, R13), and each is reported under the right rule |
| Hand-planted bugs in the P2 code | 4 of 4 caught: the Home ignoring the DWT guard (R13, then R7) or the DMT guard (R13); the SN dropping a write's RespErr (`errors_from_the_sn`); the RN dropping write poison (`poison_round_trip`) |
| `dfm run tables-check` | passes; a stale `src/gen` fails it (checked by hand) |
| Transaction-level proofs (`tests/formal_tl/run.py`) | 13 of 13 automaton properties proven over every request and every 8-message sequence (one shows that 8 messages is a completeness threshold), 34 of 34 covers reached; the Home: 4 of 4 properties, 11 of 11 covers. About 165 s with bitwuzla (`dfm run fv-tl`, in CI) (z3 does not finish one query in 600 s). The first round found six gaps in the checker; proving the Home found three more, one false positive and three Home bugs, all around Exclusives. Each is fixed and has a teeth test ([findings](tl-formal-findings.md)) |
| Table-cell mutation (`tables/table_teeth.py`) | 350 mutants (drop or add a value in every list cell, delete each forbid term, flip each shape key, drop each shape from the goal): 348 killed, 2 expected survivors with reasons, none unexpected; about 50 minutes (156 mutants before the coherent subset, K.05). The first run killed only 66: see §13.3. [Report](table-teeth-report.md) |
| `CI_SKIP_BOOTSTRAP=1 ci/run.sh` | all eight checks pass locally |
| A planted bug in the RSP bridge (one bit) | `xtor` fails 7 of 7 tests, `tlm` passes: the view split localizes it |
| `dfm run lint-rtl` | 0 findings, no baseline. The scoped lint-offs carry their reasons inline |
| `dfm run fv` (BMC, depth 30) | PASS, including per-direction data integrity and order |
| `dfm run fv-prove` (k-induction) | PASS for every control, credit, handshake and checker property. Integrity is BMC-only (`tests/formal/PROPERTIES.md`) |
| `dfm run fv-cover` | all six goals reached (up, traffic, LCrdReturn, deactivation, re-activation) |
| `dfm run fv-teeth` | 8 of 8 planted bugs caught. Two candidates were rejected as equivalent mutants, with the reasons recorded |
| `dfm run fv-sizing` | full rate needs `DEPTH >= 5` (F10); the default is now 5 |

### 13.3 Where the implementation departs from the plan

- **`fw_socket`/`fw_mirror` moved into fw-hdl** after decision 1 was
  confirmed. They were staged in this repo first, and are fw-hdl
  `d5d17c1` since 2026-10-12; [`fw-hdl-changes.md`](fw-hdl-changes.md)
  records the change, together with a patch.
- **One transactor interface for every wrapper.** `chi_link_xtor_if` is
  unparameterized and carries wire-format flits at the maximum width. Each
  wrapper writes its `chi_link_param_t` into the interface, and the bridge
  builds its `chi_link_cfg` from that, so the class side and the pins can't
  disagree. §4 promised that virtual-interface types never vary with the
  configuration; this is how it is kept.
- **The pack/unpack location.** §4 placed it in L0. It is in the class layer
  instead (`chi_wire`, run-time configured), and the cores carry wire-format
  bit vectors. The synthesizable pack functions are still to do; they come
  with an `rtl` view or a real RTL consumer.
- **Idle hold-off in the control core (`IDLE_CYCLES`, default 16).** Found by
  `l0_link`. Without it, an end with nothing to send deactivates the moment a
  peer with something to send brings the link up. The peer must follow
  before it has used a credit, re-activates, and the two livelock. Every step
  of that is legal at the pins, which is why formal did not flag it. The
  hold-off applies only to local deactivation; following a remote
  deactivation is immediate (B14.6.1).
- **FLITPEND** is held high whenever the link is not in STOP. B14.4 permits
  this; the cost is clock-gating opportunity.
- **Reset (R3) is in fw-hdl and used here.** `request_reset()` in the test
  package pulses the harness reset. `fw_root` tears the class tree down and
  builds a new one; the cores reset; `chi_link_xtor_if` drops any half-done
  handshake. `l0_link.reset_mid_traffic` checks that the reset lands
  mid-stream (in `xtor`) and that the fresh env brings the links up and
  carries traffic.
- **Pin-monitor storage.** The observation buffer in `chi_link_mon_xtor_if`
  is a fixed 1024-entry ring with an overflow check, not a queue: Verilator
  5.052 cannot wait on a queue (of any element type) reached through a
  virtual interface.
- **CI caveat.** `ci/run.sh` fetches fw-hdl from git. Until fw-hdl
  `d5d17c1` (2026-10-12), a fresh CI checkout lacked `fw_socket` and the
  restart, and failed. Two more things are needed:
  - CI also needs fw-hdl's dfm plugin installed (see Environment, below);
  - `.envrc` is now tracked, which the template relies on. The inherited
    Python `.gitignore` had been excluding it.
- **P2 slice: the test Home serializes per line.** The first L2 run found
  writes being overtaken by later reads. A Home (or SN) that answers
  CompDBIDResp before the write reaches memory still has to make the write
  visible to every later request to that line. `chi_line_lock` gives each
  completer per-line ordering: tickets are taken in arrival order and held
  until the write lands, or until the read is accepted downstream.
- **P2: scope.**
  - *Covered:* RN-I requester only; ReadNoSnp, ReadOnce,
    WriteNoSnp{Full,Ptl} and WriteUnique{Full,Ptl}; ordered reads and
    CompAck (reads and writes); retry; DMT and DWT; WriteDataCancel;
    DERR/NDERR from the SN and NDERR from the Home; poison.
  - *Not covered yet:* ReadNoSnpSep (shape `RD_DMT_SEP`),
    NCBWrDataCompAck, DBIDRespOrd and ordered writes (OWO), Exclusives
    (EXOK), DataCheck, TagMatch, RN-F (P3).
- **The flow tables (F3) are a first cut.** They cover the subset above, and
  three of the four consumers in §9 F3 are in: checking, stimulus (the
  Home's choices, the RN adapter's refusals) and coverage (shape counts
  rather than covergroups; Verilator 5.052's covergroup support is
  partial). Table-cell mutation is in (below). The fourth consumer, formal,
  is in at the transaction level (next bullet); the RTL monitor is next. The B4 state tables and the
  B4.8 snoopee relation wait for RN-F.
- **F4 done at the transaction level first.** Rather than SVA over the
  cores, the per-transaction part of the checker became pure functions
  (`chi_flow_fsm_pkg`), and fw-hdl's formal SVUnit flow proves SVUnit tests
  over them for every request and every sequence of 8 messages. A step is a
  message, not a cycle, so each proof takes under a second. They found six
  gaps that the teeth tests, the L2 suites and table mutation had not:
  RetryAck after acceptance (B2.10, B2.7.5.1), RetryAck/PCrdGrant fields
  (B4.5.4), a read mixing CompData with separate responses and a repeated
  RespSepData (B2.3.1.2), a Home sending a Subordinate a snoopable request
  (B1.6; a new table cell, `to_subordinate`), and a Home's request to a
  Subordinate expecting CompAck (B2.7.3). Two `table_teeth.py` expected
  survivors turned out to be don't-care cells, which a proof shows and a test
  cannot. To fit the prover's 2-state static subset, `chi_types_pkg` enums
  are `bit` under `FW_FORMAL` (`` `CHI_LOGIC ``) and the generated shape
  classifier has no output arguments. Details, costs and the tool
  observations: [`tl-formal-findings.md`](tl-formal-findings.md).
- **Found by the tables: a reserved Order value in our own test.**
  `l2_rn_sn.ordered_reads` sent RN requests with Order = ReqAccepted
  (0b01), which Table B2.9 reserves for RN to HN; only an HN-I/HN-F may use
  it towards its SN. The hand-written checker had no Order rule. The test now
  uses Request and Endpoint Order, and the RN adapter refuses Order values
  the table forbids.
- **CompAck timing (R7) was stricter than the spec.** The first checker
  required all read data before CompAck. B2.3.1.2 permits it after the first
  CompData (or RespSepData, plus a DataSepResp if ordered); R7 now follows
  that.
- **Write errors and combined responses.** A CompDBIDResp goes out before
  the target is accessed, so it cannot carry the target's error; the SN
  adapter and the test Home then lose it, which B9.1.4.3 permits. The error
  tests ask both for separate write responses.
- **Table-cell mutation (F3 teeth) found the checks thinner than they
  looked.** The first run killed 66 of 156 mutants. What survived, and what
  changed:
  - *Cells nothing read.* The checker routed data packets by opcode before
    consulting the table, so the data-legality cells were dead, and CompAck
    bypassed the response table. Data is now matched to its transaction by
    where it goes (data target and TxnID, or DBID-giver and DBID), and then
    judged by the table (R3); CompAck goes through the table too.
  - *Cells only the Home and checker shared.* When the Home and the checker
    read the same wrong cell they agree, and nothing fails. The teeth suite
    now has matrix tests over every (request, Order, path), (request,
    message, RespErr), (write, cancelling side), Full-write BE and (Order,
    ExpCompAck, DMT/separate/DWT) cell, judged against a second
    transcription of the spec written in the test. `l2_rn_sn` gained
    `ordered_writes`.
  - *The coverage goal.* Dropping a shape from the goal could not fail
    anything; `flow_shapes_all_seen` now also fails on a shape that was hit
    but is not a goal.
  - *Shadowed shapes.* Flipping a key of `RD_DMT_SEP` made it duplicate an
    earlier shape, which hides it; the generator now rejects that.
  - *Expected survivors (3):* ReqAccepted in the DMT and separate-response
    guards (only RN-to-HN reads are judged, and those may not use
    ReqAccepted), and dropping DBIDRespOrd (no OWO flow yet).
  - Running a bare suite task (`dfm run suites.X`) exits 0 even when tests
    fail, because only `tests`/`smoke` gate (through the suite report). CI
    uses `smoke`, so it is unaffected; the mutation runner reads the SVUnit
    verdicts instead.
- **R11 fixes from the matrix work.** B9.1.2 forbids mixing OK with EXOK in
  one transaction, but Table B9.7 requires DBIDResp to carry OK, so taken
  literally no exclusive write could pass. The checker now applies the
  mixing rules to the result-carrying messages only (Comp, CompDBIDResp,
  read data, RespSepData). It also now enforces B6.3.1: EXOK only for a
  request with Excl set.
- **Test selection.** `dfm run tests --tests <name>` reports that none of
  the needs are recognizable as tests, even with `std.Test: {name: ...}`
  tags on the matrix cells. To be looked at with dfm; full runs are
  unaffected.
- **RN-F snoops (K.07).** The B4.11.1 hazards belong to the snoop handler,
  not the adapter (§5.2 as built), and the handler is a plain port, not a
  socket/mirror. The coherent cache is tested in fw-ic-chi (`c_rnf_*`, P1.09),
  not here: `l2_rnf` uses `chi_snp_default`.
- **Not yet built from P1:**
  - Resource Planes and shared credits (cores have one RP);
  - SYSCO;
  - interface parity and DataCheck generation;
  - LDE expansion;
  - the IVPM dep-set restructure of §8. `ivpm.yaml` only gained `svunit`,
    `dv-flow-libhdltest`, `dv-flow-libformal` and `dv-flow-libhdllint` in
    `dev`.
- **Environment.** fw-hdl's dfm plugin (`packages/fw-hdl/python`) was not
  installed in `packages/python`; without it `project.dv` does not load. It
  was installed in editable mode. IVPM should install it from the `dev`
  dep-set.

### 13.4 Next

1. ~~Upstream the fw-hdl changes~~ (done: fw-hdl `d5d17c1`). Confirm CI
   goes green, and install fw-hdl's dfm plugin there.
2. P1 remainder: RP and shared credits in the cores (and in the proof),
   SYSCO.
3. F4 follow-ups ([findings](tl-formal-findings.md) §8): two transactions with explicit routing
   (R1, P-credits); the RN adapter's decisions as pure functions, like the
   Home's; the automaton as an RTL monitor on the cores in SymbiYosys; the
   Home's AllowRetry to the SN.
4. F3 follow-ups: the shapes and messages not yet produced (ReadNoSnpSep,
   NCBWrDataCompAck, DBIDRespOrd/OWO, Exclusives), which would also retire
   the expected survivors in `tables/table_teeth.py`.
5. P3: the RN-F first cut is in (K.07). Still to come: DCT/forwarding
   snoops, partial and Fwded snoop responses, RespErr and poison on snoops,
   DVM.

## 14. Sources

- AMBA CHI Architecture Specification, IHI0050 Issue H (local copy, not to be
  committed). Chapters B1–B16 and Part C were reviewed for this document.
- `featherweight-hdl/fw-hdl`: `src/` (kernel, std), `skills/`, `spl-formal.md`,
  `formal-transactor-bridge.md`, `tl-formal-spec.md`, `zuspec-semantics.md` §7,
  `examples/xls/`.
- `packages/fw-proto-wb`: `src/`, `tests/`, `tests/formal/PROPERTIES.md`,
  `docs/architecture.md`, `docs/protocol-property-checking.md`.
- `packages/pss-registers-up`: the template (`flow.yaml`, `ivpm.yaml`, `ci/`, workflows).
- `psstools/pssc/docs/design/chi-fw-hdl-brief.md`: the earlier CHI brief.
- `packages/dv-flow-libproject` (`project.dv`), `packages/dv-flow-libhdltest`
  (`hdltest.svunit`), `packages/zuspec-dataclasses` (`bundle`/`mirror`).
