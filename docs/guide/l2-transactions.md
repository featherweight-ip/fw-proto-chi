# L2 and L3: transactions and memory

L2 is CHI's protocol layer at transaction granularity: **one call is one
whole CHI transaction**, from request to completion. The adapters run the
flows underneath: TxnID and DBID allocation, beats and DataIDs, retry with
P-credits, CompAck, DMT and DWT.

```{admonition} Scope
:class: note
The implemented subset is the non-coherent one, between an RN-I, a Home
(HN-I) and an SN-I: ReadNoSnp, ReadOnce, WriteNoSnp{Full,Ptl} and
WriteUnique{Full,Ptl}, with ordered reads and writes, CompAck, retry, DMT,
DWT, WriteDataCancel, DERR/NDERR and poison. ReadNoSnpSep,
NCBWrDataCompAck, Exclusives, DataCheck, TagMatch and RN-F (snoops) are not
implemented yet.
```

## One API for both roles

```systemverilog
interface class chi_xact_if;
    pure virtual task xact(output chi_xact_rsp_t rsp, input chi_xact_req_t req);
endclass
```

{sv:class}`chi_xact_if` is shared by requester and completer, as
`wb_proto_if` is in fw-proto-wb:

- a **requester** adapter ({sv:class}`chi_rn_adapter`) *provides* it to
  callers, who issue transactions;
- a **memory or target model** ({sv:class}`chi_mem_model`) *provides* it to a
  completer adapter ({sv:class}`chi_sn_adapter`), which asks it for results.

Many `xact` calls may be in flight at once from many processes. Each blocks
only on its own transaction.

### Request and response

{sv:type}`chi_xact_req_t` is a transaction as its requester sees it: opcode,
address, Size, PAS, MemAttr, SnpAttr, Order, ExpCompAck and QoS, plus, for
writes, **line-positioned** data, BE and poison (byte *k* of the 64-byte line
containing `addr` is `data[8k +: 8]`), and a `cancel` knob that sends
WriteDataCancel instead of data. Start from {sv:func}`chi_xact_req_init`.

{sv:type}`chi_xact_rsp_t` carries the line read (valid within the
Size-aligned window), its poison, the final Resp, the worst RespErr seen
(IHI0050H B9), and how many RetryAcks the transaction took.

```systemverilog
chi_xact_req_t r = chi_xact_req_init();
chi_xact_rsp_t s;
r.opcode = CHI_REQ_WRITE_NO_SNP_PTL;
r.addr   = 'h1040;
r.size   = 3;                                  // 8 bytes
r.data[8*0 +: 64] = 64'hcafe_f00d_dead_beef;   // line byte 0 = addr[5:0]
r.be     = chi_window_be(r.addr, r.size);
env.rn.xact.xact(s, r);
if (s.resp_err != CHI_RESPERR_OK) $error("write failed: %s", s.resp_err.name());
```

### Packetization helpers

Package-level functions shared by every L2 component:
{sv:func}`chi_data_ids` (the DataIDs a transaction uses for its Size and the
link's Data_Width, IHI0050H B2.9.4), {sv:func}`chi_window_be`,
{sv:func}`chi_beat_from_line` / {sv:func}`chi_line_from_beat`, and
{sv:func}`chi_poison_to_beat` / {sv:func}`chi_poison_from_beat` (poison
travels per 8-byte chunk, IHI0050H B9.2.1).

## The RN-I adapter

{sv:class}`chi_rn_adapter` turns `xact` calls into CHI flows over an RN link
socket. It provides `xact` (through {sv:macro}`FW_CHI_XACT_IMP`) and holds
the socket `chi`.

- **Reads**: CompData, or RespSepData + DataSepResp, from the Home or (DMT)
  from the Subordinate; ReadReceipt when Order ≠ 0; CompAck to HomeNID with
  TxnID = DBID when ExpCompAck.
- **Writes**: DBIDResp / DBIDRespOrd + Comp, or CompDBIDResp. Data goes to
  the DBIDResp's SrcID with TxnID = DBID (the Subordinate's, under DWT), only
  after the DBID arrives and never waiting for Comp (IHI0050H B2.7).
- **Retry**: a RetryAck takes the transaction off the link until a PCrdGrant
  of the matching PCrdType is banked (it may already have arrived). The
  request is then re-sent with AllowRetry = 0 and that PCrdType. Each grant
  serves exactly one retried request (B2.10). When several wait for one
  type, the adapter chooses, deterministically: a grant, or a request that
  starts waiting, at time t takes part only in choices made after t, and
  the waiting requests with the lowest TxnIDs get the credits there are.
- **Refusals**: it refuses Order values the flow tables forbid for the
  request, instead of sending them.
- **Target**: every request goes to `home_id`, unless a subclass overrides
  `tgt_of(addr)`, the requester's system address map (IHI0050H B1.4), as a
  system with several Home slices does.

Inbound flits are queued per transaction by TxnID and never block the link.
Anything that matches no transaction is counted in `n_errors`.
`max_outstanding` (constructor, default 64) bounds the TxnID pool.

## The SN adapter

{sv:class}`chi_sn_adapter` serves the requests a Home sends on an SN link,
from a target model bound to its `mem` port. It sends CompData to ReturnNID
(DMT when the Home asked for it), DBIDResp + Comp or CompDBIDResp (DWT when
DoDWT is set), and passes the target's RespErr back. Every request is served
by its own process, and same-line requests are served in arrival order
({sv:class}`chi_line_lock`).

Its flow shape comes from {sv:class}`chi_completer_policy`, randomized per
request unless `randomize_policy` is 0.

```{note}
A CompDBIDResp is sent before the target is accessed, so it cannot carry the
target's error; IHI0050H B9.1.4.3 permits losing it. A test that wants a write
error reported sets `pol.comb_write_rsp = 0` for separate responses.
```

## The test Home

{sv:class}`chi_test_home` is a minimal interconnect for tests: one RN link,
one SN link, and a Home between them that passes each request through to the
SN. It is also the **router**: a flit whose TgtID is not the Home's goes out
on the link of the node it names, which is what lets the SN answer the RN
directly (DMT) and the RN write to the SN directly (DWT).

Each request's flow shape is drawn from {sv:class}`chi_home_policy` (retry
or accept, DMT, separate read responses, DWT, CompDBIDResp, and whether the
PCrdGrant precedes the RetryAck), and turned into a plan by the pure
functions of {sv:package}`chi_home_plan_pkg`. A choice the flow tables forbid
for the request is never taken, and `tests/formal_tl` proves that every plan
gives the requester a flow the automaton accepts.

| Knob | Effect |
|---|---|
| `pol.retry_pct` | probability (%) of RetryAck when AllowRetry is set (default 0) |
| `pol.comb_pct` | probability of CompDBIDResp for writes (default 50) |
| `pol.dwt_pct` | probability of DWT where permitted (default 33) |

The Home's behaviour itself -- per-line serialization, the plan, carrying it
out, faults, retry, the CompAck wait -- is {sv:class}`chi_home_core`, which
has no links. `chi_test_home` adds the two links, the routing and the random
policy; a system with a network puts the same core on the network instead,
saying where messages go (`to_rn_*`, `to_sn_*`, `sn_of`) and how each
request's choices are drawn (`draw`).
| `set_error(addr, NDERR)` | the Home answers that line with NDERR itself, without the SN |

## The memory model

{sv:class}`chi_mem_model` answers `chi_xact_if`: reads return the line, and
writes update the bytes whose BE is set. Unwritten bytes read as a fixed
function of their address ({sv:func}`chi_mem_model::init_line`), so a read
before any write is still checkable. `set_error(addr, e)` makes every access
to a line answer RespErr `e`; poison is stored per 8-byte chunk.

## L3: `fw_mem_if` over CHI

{sv:class}`chi_to_mem` provides fw-hdl's protocol-independent `fw_mem_if`
over a requester's `chi_xact_if`, so a model written against `fw_mem_if`
survives a change of bus. Each access is one CHI transaction of the access's
own size:

| Access | Opcode (default) | For coherent memory |
|---|---|---|
| read | `read_op = ReadNoSnp` | `ReadOnce` |
| write | `write_op = WriteNoSnpPtl` | `WriteUniquePtl` |

`err` is 1 when the transaction completes with DERR or NDERR. Accesses must
be naturally aligned and no wider than a line.

```systemverilog
typedef fw_mem_if #(logic [51:0], logic [63:0], logic [7:0]) mem_if_t;
chi_to_mem #(logic [51:0], logic [63:0], logic [7:0]) to_mem;
fw_port #(mem_if_t) mem;                   // what a protocol-independent model holds

function void connect();
    to_mem.xact.connect(rn.xact);          // L3 onto the RN adapter's L2 export
    mem.connect(to_mem.mem);
endfunction

task run();
    bit err; logic [63:0] data;
    mem.t.write(err, 'h2000, 64'h0123_4567_89ab_cdef, 8'hff);
    mem.t.read(data, err, 'h2000);
endtask
```

## Putting it together

The L2 test env, `chi_test_pkg::chi_l2_env`, is the reference assembly:

```text
callers ─▶ to_mem ─▶ rn (chi_rn_adapter)
                      rn.chi ⇄ RN link ⇄ home.rn
                                         home (chi_test_home)
                                         home.sn ⇄ SN link ⇄ sn.chi
                                                             sn (chi_sn_adapter) ─▶ mem (chi_mem_model)
monitor taps / pin monitors ─▶ fan ─▶ chk (chi_flow_check), recorder
```
