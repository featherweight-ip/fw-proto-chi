# Monitoring and checking

Two checkers, at two levels. {sv:mod}`chi_link_checker` watches pins.
{sv:class}`chi_flow_check` watches transactions. Both see every flit in
every view, so a test needs no checking code of its own beyond reading their
verdicts.

## Observing flits: `chi_mon_if`

{sv:class}`chi_mon_if` has one method, `observe(chi_msg m)`. It is a
**function**: observing never consumes time and never blocks a link. A
{sv:class}`chi_msg` is one protocol flit that crossed a link: the link name,
the direction ({sv:type}`chi_dir_e`, named from the node's side, so `UP` is
node → interconnect), the channel, the time and the flit. Link flits are
never published.

| Publisher | View | Where it sits |
|---|---|---|
| {sv:class}`chi_rn_link_tap`, {sv:class}`chi_sn_link_tap` | `tlm` | in the middle of a socket-to-mirror bind |
| {sv:mod}`chi_link_mon_xtor` + {sv:class}`chi_link_mon_xtor_bridge` | `xtor` | on the pins, passively |

| Subscriber | Does |
|---|---|
| {sv:class}`chi_flow_check` | follows every transaction and checks it |
| {sv:class}`chi_mon_recorder` | keeps every message; `+chi_mon_trace` prints them; `select()` returns one link, direction and channel in order |
| {sv:class}`chi_mon_fanout` | one-to-many: fw ports bind to a single provider, so several subscribers hang off a fanout |

A tap forwards each call unchanged and publishes it once the far side has
accepted it. Its `mon` port is optional; unbound, the tap is a plain
pass-through:

```systemverilog
rn.chi.connect(tap.node);      // the RN's socket to the tap's mirror
tap.icn.connect(icn.chi);      // the tap's socket to the interconnect's mirror
tap.mon.connect(fan.in);       // publish
fan.subscribe(chk);            // connect(): fan out to subscribers
fan.subscribe(rec);
```

## The pin checkers

See {doc}`transactors` for {sv:mod}`chi_link_checker` (one per channel and
direction) and {sv:mod}`chi_link_ctrl_checker` (one per component). In the
`xtor` view a violation stops the simulation.

## The flow checker

{sv:class}`chi_flow_check` subscribes to `chi_mon_if` and follows every
transaction on every link from request to completion, and every snoop from
the Home to its answer. It covers the non-coherent subset (ReadNoSnp,
ReadOnce, WriteNoSnp, WriteUnique) and the first-cut coherent subset:
ReadClean, ReadShared, ReadUnique; CleanUnique, MakeUnique, Evict,
CleanShared, CleanInvalid, MakeInvalid; WriteBackFull, WriteCleanFull,
WriteEvictFull; the non-forwarding snoops and their responses. It checks
fourteen rules from IHI0050H:

| Rule | Checks |
|---|---|
| R1 | a requester never has two outstanding requests with one TxnID, nor a Home two outstanding snoops on a link; a Home may reuse the TxnID of a DMT ReadNoSnp to a Subordinate once the ReadReceipt is in (B2.4.2, Table B2.6) |
| R2 | every response and data message belongs to an outstanding transaction |
| R3 | response and data opcodes are legal for the request; a Home sends a Subordinate only Non-snoopable requests (B1.6); Excl only where permitted (B13.10.27) |
| R4 | ReadReceipt only when Order ≠ 0, at most once |
| R5 | read data: exactly the expected DataIDs for Size and Data_Width (B2.9.4), no duplicates, one Resp, one RespSepData; an ordered read gets a ReadReceipt or RespSepData |
| R6 | write data only after a DBID, to the DBID-giver with TxnID = DBID, one packet per expected DataID; one Resp in a CopyBack's data |
| R7 | CompAck only when ExpCompAck, only once permitted (B2.3.1.2, B2.3.2.1, B2.3.5), to the Home with TxnID = DBID; never on a Home-to-Subordinate request (B2.7.3); ExpCompAck set or clear as Table B2.8 requires; a CopyBack sends CompAck after Comp whatever ExpCompAck says, and never after CompDBIDResp (B2.3.2.3) |
| R8 | RetryAck only when AllowRetry, and before anything that accepted the request; a resend needs a granted, unused P-credit of its type (B2.10); RetryAck and PCrdGrant carry zero RespErr and Resp (B4.5.4) |
| R9 | at the end, no transaction or snoop is open and no P-credit is unused |
| R10 | Order is permitted for the request and the link |
| R11 | RespErr permitted per message; EXOK only with Excl (B6.3.1); NDERR in all read data packets or none; the B9.1.2 / B9.1.4 mixing rules |
| R12 | write data BE within the window, full for a Full write (a CopyBack's too); WriteDataCancel only where permitted, never to Device memory, with BE all 0; CopyBackWriteData_I with BE all 0 (B2.9.3.1) |
| R13 | the flow shape is permitted for the request (DMT, DWT, separate responses); a read takes one shape; under DoDWT the DBIDResp goes to ReturnNID; the Exclusive-read restrictions of B6.3.1; Comp to a CopyBack only when its CAH is 1 (B2.3.2.3, Table B2.13) |
| R14 | a snoop carries RetToSrc and DoNotGoToSD as B4.9 and B13.10.36 permit; it is answered once, by one SnpResp or by SnpRespData / SnpRespDataPtl (not both, and not a forwarding response, B4.3) for every DataID of the line with one Resp; no data for SnpMakeInvalid; SnpRespData enables every byte (B2.9.3.3); an NDERR reports state I (B9.1.3). Snoop RespErr is R11 (Table B9.15) |

A violation is counted and printed. Tests read the verdict:

| Member | Meaning |
|---|---|
| `n_errors`, `last_error`, `last_rule` | violations so far, and the last one |
| `rule_hits[rule]` | violations per rule |
| `check_quiescent()` | R9 at the end of a test; returns the number of open transactions |
| `n_txns_done`, `shape_hits[shape]`, `n_retried` | coverage: completed requester-side transactions per flow shape |
| `n_snps_done` | snoops answered |
| `n_unchecked`, `unchecked_hits["CH Opcode"]` | messages outside the checked subset, in total and per opcode (see below) |

```systemverilog
task teardown();
    void'(env.chk.check_quiescent());
    `FAIL_UNLESS_EQUAL(env.chk.n_errors, 0)
endtask
```

### Unchecked messages

The checker judges the opcodes its flow tables cover. A request with no
flow-table entry (ReadNotSharedDirty, WriteBackPtl, Atomics, stashing, ...),
a snoop the tables do not cover (the forwarding snoops, stash and DVM
snoops) and its responses are
**unchecked**: counted in `n_unchecked`, and per channel and opcode in
`unchecked_hits` (keys like `"REQ CHI_REQ_READ_NOT_SHARED_DIRTY"`), but not
failed. The messages of an unchecked transaction are counted with
it rather than failing R2: the checker follows it by its requester TxnID,
its data target, and any DBID it is given, so its CompData, CompAck and
write data are found. P-credits (R8, R9) still apply to an unchecked
request.

A test that must judge everything it sends requires zero:

```systemverilog
`FAIL_UNLESS_EQUAL(env.chk.n_unchecked, 0)
```

### How it is built

The checker is split into two parts:

- **What relates transactions** stays in the class: finding which
  transaction a message belongs to (by TxnID, DBID, CompAck target and
  ReturnNID aliases), TxnID reuse (R1), P-credits (R8), quiescence (R9) and
  reporting.
- **Everything about one transaction** (R3–R13) is the flow automaton in
  {sv:package}`chi_flow_fsm_pkg`, and everything about one snoop (R14) its
  snoop automaton: pure, synthesizable functions over a packed state, proven
  at the transaction level. The spec-derived cells they read
  come from the generated {sv:package}`chi_flow_tables_pkg`. See
  {doc}`flow-tables`.

The class therefore does no rule logic of its own, and the automaton that
sim runs is the one formal proves.
