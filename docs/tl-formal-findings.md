# Formal above RTL: what the CHI flow checker taught us

Status: experiment and results, 2026-10-12 (second round the same day:
the test Home proven, §4.7; mutation runs, §3.1). Design §9 F4, done at
the transaction level with tools that exist today.

The question was how much formal verification we can do above RTL, at the
method-call (TLM) level. This note records what was tried on the CHI kit,
what it found, what it cost, and where it stops. Spec references are to
IHI0050H; the spec text itself is not reproduced.

## 1. Short answer

A good deal, and cheaply, **when the logic is written as pure functions over
a bounded state**. A transaction-level transition system with "one step =
one message" is a small problem for an SMT solver:

- 13 properties of the flow checker, each over **every request and every
  sequence of 8 response/data messages**, prove in well under a second each;
- 34 cover goals (each flow shape, each request, each message a class may
  carry, retry, cancel, exclusives, the Home's own flows) are all reached,
  so none of the proofs is vacuous;
- a further property shows that 8 messages is enough: every run of 8
  accepted messages has ended, so the proofs hold for transactions of any
  length;
- the test Home's decisions, moved into pure functions, are proven to give
  a correct requester a correct flow for **every** request, policy draw,
  injected error, Subordinate answer and arrival order (4 properties, 11
  covers, about 140 s; §4.7);
- the whole suite, 62 queries, runs in under 3 minutes (about 18 s without
  the Home).

The first round found **six real gaps in the flow checker** (§4). The
checker had passed 22 hand-written teeth tests, 15 L2 tests in two views
and a 153-of-156 table-cell mutation score. The second round, proving the
Home, found three more checker gaps, the checker's **first false positive**
(a legal exclusive read it rejected), and three Home bugs, all around
Exclusives (§4.7). Mutation then found the proofs' own blind spots (§4.8).

It stops at the edge of the pure-function subset. Routing messages to
transactions across associative arrays and the RN adapter are classes; the
Home is in because its decisions were pulled out of its tasks (§6).

## 2. What was built

| Piece | File | What it is |
|---|---|---|
| The automaton | `src/flow/chi_flow_fsm_pkg.sv` | Everything `chi_flow_check` checks about **one** transaction (rules R3–R13), as pure functions over a packed state: `chi_ff_start(req)`, `chi_ff_step(state, msg)`. Synthesizable and 2-state |
| The class checker | `src/class/chi_flow_check.svh` | Now only what relates transactions to each other: which transaction a message belongs to (TxnID, DBID, CompAck, ReturnNID keys), TxnID reuse (R1), P-credits (R8), quiescence (R9), and reporting. It calls the automaton for everything else, so **what is proven is the code that checks in simulation** |
| The spec oracle | `tests/oracle/chi_spec_oracle_pkg.sv` | A second, independent transcription of the table rules, now shared by the checker-teeth matrices and the proofs |
| The proofs | `tests/formal_tl/chi_flow_fsm_unit_test.sv` | Ordinary SVUnit tests: `std::randomize` a request and 8 messages, run the automaton, `FAIL_IF` a property. fw-hdl's formal SVUnit flow (`python -m fw.hdl.formal`, `formal-svunit.md`) makes the randomized values symbolic, the constraints assumptions and every `FAIL_*` an obligation |
| The Home's decisions | `src/flow/chi_home_plan_pkg.sv` | `chi_hp_plan()` and one function per field value the Home decides; `chi_test_home` calls them |
| The Home proofs | `tests/formal_tl/chi_home_plan_unit_test.sv` | The plan composed with the automaton on the Home's two links (§4.7) |
| The runner | `tests/formal_tl/run.py` | Runs the prover and reads the result; treats `cover_*` tests as covers (§5.4); prints each witness or counterexample as a message sequence (`show_cex.py`) |
| Mutation by proof | `tables/table_teeth.py --formal` | The table-cell mutants of F3, judged by the proofs instead of the simulation suites |

Each property compares what the automaton **accepts** (no violation up to
the end of the transaction) with something independent of it: the oracle
package, or facts the test computes itself from the raw messages ("a
RetryAck came after a response that accepted the request").

## 3. Results

| Run | Result |
|---|---|
| Properties (K = 8 messages) | 13 of 13 proven, one of them that K = 8 is a completeness threshold |
| Covers | 34 of 34 reached |
| The Home | 4 of 4 properties proven, 11 of 11 covers reached |
| Wall time, 62 queries | about 165 s, 18 s of it the automaton (bitwuzla; `dfm run fv-tl`) |
| Table mutants, judged by the proofs alone | see §3.1 |
| The automaton as RTL (sv2v, then Yosys `synth`) | 1113 cells, 169 flops for a one-transaction monitor |

### 3.1 Table mutation: proofs vs. simulation

Not yet measured: `table_teeth.py --formal` exists; a full run was started and
stopped (it competed for CPU with the simulation run). On the 12 mutants it
reached, the proofs killed 8.

### 3.2 Solvers: dv-solve vs. bitwuzla (and z3, boolector)

**z3 is out.** On one 125 KB query (8 messages, `accepted_retry_is_first`)
z3 gave no answer in 600 s; boolector took 0.36 s and bitwuzla 0.16 s.

**dv-solve, as it stands.**

| Build | Result on the K = 8 suite |
|---|---|
| 0.2.3 in `packages/dv-solve` (022f744) | `unknown` on 21 of 22 queries, with no diagnostic. At K = 7 still 11 `unknown` |
| HEAD of `~/projects/fvutils/dv-solve` (de3a3f8 plus its uncommitted working tree), built out of tree | rejects 21 of 22: `define-fun has too many parameters`. At K = 7 it runs the whole suite correctly |
| the same with `SMT2_MAX_FUN_PARAMS` raised from 8 to 32 (scratch copy) | all 22 verdicts identical to bitwuzla; 6.2 s against 8.9 s end to end |

The limit: fw-hdl's prover encodes a test as one `define-fun` with one
parameter per randomized value, and dv-solve's SMT2 front end accepts at most
8 (`smt2_frontend.h`). A request plus 8 messages is 9. Any formal SVUnit
test with more than 8 randomized values hits it. Whether 0.2.3's bare
`unknown` comes from the fixed-size pools that HEAD's "dynamic pool" commits
replace is a guess, not checked.

**Per query** (the 44 saved queries of the K = 8 suite, median of 3 wall
times including parsing; dv-solve with the raised limit). All answers agree.

| | bitwuzla | boolector | dv-solve |
|---|---|---|---|
| fixed cost (a trivially sat vacuity query) | 0.09 s | 0.31 s | 0.05 s |
| covers and counterexamples (sat), typical | 0.13–0.21 s | 0.18–0.36 s | 0.05–0.09 s |
| easy proofs (unsat), typical | 0.14–0.24 s | 0.19–0.38 s | 0.07–0.16 s |
| `accepted_resperr_is_permitted` (unsat) | 0.53 s | 0.49 s | 0.57 s |
| `eight_messages_end_every_clean_run` (unsat) | 0.31 s | 0.29 s | 0.37 s |
| `accepted_is_complete` (unsat), the hardest | 0.58 s | 0.53 s | 1.01 s |

`--engine=bitblast`, `cdcl` and `auto` give the same times except on the
tiny `tables_match_spec` (cdcl 0.23 s, the others 0.003 s), so `auto` picks
bit-blasting here.

**Scaling with sequence length** (whole prover per test, seconds):

| Test | K | bitwuzla | dv-solve |
|---|---|---|---|
| `accepted_is_complete` | 8 / 12 / 16 | 0.66 / 0.95 / 1.19 | 1.08 / 1.32 / 2.35 |
| `accepted_resperr_is_permitted` | 8 / 12 / 16 | 0.63 / 0.92 / 1.27 | 0.60 / 1.18 / 1.43 |
| `accepted_retry_is_first` | 8 / 12 / 16 | 0.24 / 0.85 / 1.18 | 0.12 / 0.25 / 0.39 |
| `eight_messages_end_every_clean_run` | 8 / 12 / 16 | 0.40 / 0.68 / 0.80 | 0.42 / 0.43 / 0.40 |
| `cover_rd_128b_ordered_ack` (sat) | 8 / 12 / 16 | 0.35 / 0.63 / 0.85 | 0.17 / 0.21 / 0.35 |

So: dv-solve is faster on satisfiable queries (covers, counterexamples)
and on the easier proofs, by 2–3×, and grows more slowly on them; bitwuzla
is about 2× faster on the hardest proof, and the gap widens with K. At this
size every query is around a second either way, so for this suite the
practical difference is the parameter limit, not speed.

`run.py` keeps bitwuzla as its default until the limit is lifted;
`--solver dv-solve` with `DV_SOLVE_SMT2` selects dv-solve.

## 4. What the proofs found

Each was found by a property failing, decoded by `show_cex.py`, checked
against the spec, fixed in the automaton (or the tables), and given a
simulation teeth test in `tests/unit/l2_checker_teeth_unit_test.sv` so that
the class checker's routing is covered too.

| # | Gap | Found by | Spec | Fix | Teeth test |
|---|---|---|---|---|---|
| 1 | A RetryAck after a response that had accepted the request (ReadReceipt, RespSepData, DBIDResp, data) was accepted | `accepted_retry_is_first` | B2.10, B2.7.5.1 | R8 | `r8_retry_after_accept` |
| 2 | A RetryAck (and a PCrdGrant) with RespErr or Resp not zero was accepted | `accepted_resperr_is_permitted` (witness: RetryAck with EXOK) | B4.5.4 | R8 | `r8_retry_and_grant_fields` |
| 3 | A read answered by CompData **and** RespSepData/DataSepResp completed as a clean read | `accepted_read_is_one_shape` | B2.3.1.2 | R13 | `r13_read_mixed` |
| 4 | A Home sending a Subordinate a snoopable request (ReadOnce, WriteUnique) was accepted | `accepted_read_is_one_shape` (the witness was a Home-to-SN ReadOnce) | B1.6 (SN-F, SN-I), C3.2 | new table cell `to_subordinate`, R3 | `r3_snoopable_to_subordinate` |
| 5 | A Home's request to a Subordinate with ExpCompAck = 1, and its CompAck, were accepted | a cover witness (`cover_home_read`) | B2.7.3 | R7 | `r7_home_expects_compack` |
| 6 | A second (third, fourth) RespSepData was accepted | a cover witness (`cover_rd_home_sep` had four) | B2.3.1.2 | R5 | `r5_second_rsp_sep` |

None of these was produced by the test Home, so the L2 suites could not
have shown them; the hand-written teeth tested what I thought of. The
proofs ask "is there **any** sequence that the checker accepts and the spec
does not", which is the question a checker's author does not think to ask.

Two kinds of output did the finding: counterexamples to properties, and the
**witnesses of covers**. A witness is the solver's choice of a legal-looking
transaction, and reading one is reading a transaction nobody designed.
Gaps 5 and 6 were found that way, not by a property.

### 4.7 The test Home, proven (second round)

The Home's decisions now live in `src/flow/chi_home_plan_pkg.sv`, pure
functions that `chi_test_home` calls: `chi_hp_plan()` turns the policy's
random draw into what the Home does with a request (retry, ReadReceipt,
answer with its own error, DMT, separate responses, DWT, CompDBIDResp, the
request to the SN), and one function per field value it sends (data
opcode, every RespErr). `tests/formal_tl/chi_home_plan_unit_test.sv` composes
the plan with the automaton on both of the Home's links:

- the request, the draw, the injected error, everything the SN answers, the
  requester's write data and the arrival order at the requester are free;
  the RSP and DAT channels are unordered, so a ReadReceipt or RespSepData
  may arrive before or after the data, and with DWT the Home's Comp before
  or after the SN's DBIDResp and the data;
- the SN's side is **assumed** clean and complete (assume-guarantee);
- proven: the Home's request to the SN is accepted
  (`home_sn_request_accepted`); a correct requester then gets a clean,
  complete flow (`home_requester_flow_accepted`); an Exclusive's result is
  the SN's (`home_exclusive_result_is_the_sns`); the Home produces only
  shapes that are coverage goals (`home_shape_is_a_goal`);
- 11 covers: each produced shape through the Home, retry, the Home's own
  error on a read and on a write, data overtaking the ReadReceipt, and the
  Home's Comp overtaking the DWT DBIDResp.

This is the first proof in the **completeness** direction: the automaton
proofs of §4 show that what it accepts is legal; these show that the legal
flows the Home makes are accepted. It found:

| # | Finding | Kind | Spec | Fix | Teeth test |
|---|---|---|---|---|---|
| 7 | Excl=1 on ReadOnce or WriteUnique was accepted; the Home passed it on to the SN, whose EXOK it then forwarded on a WriteUnique's Comp | automaton gap | B13.10.27 | table `exclusive`, R3 | `r3_excl_matrix` |
| 8 | **A legal flow was rejected**: an ordered Exclusive ReadNoSnp that passes (ReadReceipt OK, CompData EXOK) failed R11 "OK with EXOK", because the ReadReceipt's OK was counted as a result | automaton false positive | Table B9.2, B9.1.2 | ReadReceipt is not a result | `r13_exclusive_read` |
| 9 | An Exclusive ReadNoSnp with separate responses was accepted (EXOK cannot be expressed that way), and the Home chose them; DMT for an Exclusive that passes was accepted, and the Home chose DMT | automaton gap and Home bug | B6.3.1, Table B9.3 | R13 (fixed rules, both links); the plan never takes either for an Exclusive | `r13_exclusive_read` |
| 10 | For an Exclusive write the Home could choose CompDBIDResp, answering OK (fail) before the SN's monitor decided | Home bug (semantic; no protocol rule broken) | B6.3.1, B6.3.4 | no CompDBIDResp for an Exclusive | the new property |
| 11 | `set_error(addr, EXOK)` made the Home answer EXOK to a non-exclusive | Home precondition | B6.3.1 | `set_error` refuses EXOK | — |

Finding 8 is the first false positive. The §4 proofs could not see it: they
only ask whether what is accepted is legal. A completeness question needs a
model of a correct counterpart, and the Home is one.

The order in which the Home's tasks send what the plan decides is still the
class's, written into the test by hand; `chi_flow_check` checks it in every
simulation. The PCrdGrant after a RetryAck is not modelled.

### 4.8 The proofs' own gaps, found by mutation

The first full `table_teeth.py --formal` run (on the proofs of §4, before
§4.7) left 25 table mutants alive that the simulation suites kill, all in
the message-class cells. Two kinds:

- **soundness**: nothing checked that an accepted message belongs to the
  transaction's class, so a table letting a read carry a Comp went unseen.
  New property `accepted_messages_are_of_the_class`, against a new oracle
  (`spec_rsp_in_class`, `spec_dat_in_class`);
- **vacuity**: covers were per shape, not per request or per message.
  Dropping ReadOnce from the read class makes every property hold for
  ReadOnce trivially. New covers: one per request of the subset, one per
  (class, message) cell of the tables.

The simulation run in turn left one real survivor: `to_subordinate
+WRITE_UNIQUE_FULL`, because the teeth test tried ReadOnce and WriteUniquePtl
only. It is now a matrix over all six requests against the oracle
(`r3_to_subordinate_matrix`).

### 4.9 A wrong property

`accepted_shape_is_permitted` first failed with a Home-to-SN read using
separate responses at Order = ReqAccepted. The property applied the
DMT/separate-response guards (Table B2.6) to every read; they are guards on
a requester's request, RN-to-HN only. The property was wrong, not the
checker. Formal checks the specification as much as the design.

### 4.10 Don't-care cells

`tables_match_spec` first failed at Order = ReqAccepted: the table permits
DMT there and the oracle forbids it. Neither is wrong: DMT is judged on
RN-to-HN reads, which may not use ReqAccepted (R10), so the cell is a
don't-care. These are exactly two of the three expected survivors of
`table_teeth.py`, which could only say "no test kills this". The proof says
why: no input reaches it. The property now assumes the reachable domain.

### 4.11 Seen, not fixed

- **Sender identity.** Witnesses include a requester that "gives itself" a
  DBID, and write data that "the Home sends to itself". The automaton only
  sees whether a sender is the request's target or source; a check that
  responses to a requester do not come from the requester belongs in the
  class layer, which knows the direction.
- **ReadReceipt together with RespSepData** for one ordered read is
  accepted. Whether the spec permits both needs a closer reading of B2.7.5
  and B2.3.1.2 than I have done.
- **The Home cannot take a RetryAck from the SN.** It sends the SN
  AllowRetry = 1 but waits for data or a Comp that a retried request never
  gets. The proof assumes the SN completes; the SN transactor never
  retries. Either AllowRetry = 0 with a P-credit, or a retry path.
- **B6.3.1 and DWT**: an Exclusive WriteNoSnp must not use DWT when the
  monitor is at the Home and the check fails. This Home has no monitor, so
  it does not apply here; a Home with one would need the rule.

## 5. Why it is cheap here

### 5.1 A step is a message

The K = 8 bound covers the longest accepted transaction in the subset (a
64-byte read on a 128-bit link: four DataSepResp, RespSepData, ReadReceipt,
CompAck). On pins the same transaction is a REQ flit, up to seven RSP/DAT
flits, credits for each and the link handshake: tens of cycles. RTL BMC has
to unroll all of them, per transaction, and could not choose the messages
freely without a free-stream harness around the link cores.

### 5.2 Only what the property needs is in the state

Data payloads are not modelled at all (the checker never reads them), node
IDs are opaque values that are only compared, and BE is 64 bits per
message. That is data independence (`spl-formal.md` §3) by construction:
the automaton's interface was written to carry what the rules read.

### 5.3 One transaction at a time

The rules split cleanly. Everything about one transaction is the automaton;
everything that relates transactions is routing, in the class. The proofs
cover the first part for all inputs. The second part (R1, R2, R8 P-credits,
R9) is still checked only in simulation.

### 5.4 Covers keep the proofs honest

"Proven" for `clean && s.done -> P` is vacuous if no clean completed
transaction exists. The prover reports a vacuous **assumption** but not an
unreachable **obligation** (that is `formal-svunit.md` F8, proposed). Each
flow shape therefore has a cover: a test whose `FAIL_IF` is the goal, so a
counterexample is the witness. Covers are `ifdef FW_FORMAL`, because in
simulation reaching the goal would be a failure.

## 6. Where it stops

- **Classes, queues and associative arrays are outside the static subset.**
  The routing layer and the RN adapter are classes. The test Home's
  decisions were moved into pure functions and are now proven (§4.7); the
  order in which its tasks act on them is not, and is checked in
  simulation. The pattern (decide in a pure function, act in the class) is
  what brings a class component in.
- **Stateful sequences across transactions** (TxnID reuse, P-credit
  accounting, retry races) need either two automata and explicit routing in
  the test body, which is still pure and probably feasible, or fw-hdl's F6
  (procs by BMC).
- **The bound is not a limit here.** `eight_messages_end_every_clean_run`
  proves that every run of 8 accepted messages has ended, and a transaction
  cannot continue after it ends, so K = 8 is a completeness threshold: the
  bounded proofs hold for every length. This is specific to a
  per-transaction automaton; multi-transaction properties will need
  induction or a larger bound.

## 7. Tool findings (fw-hdl's formal SVUnit flow)

No fw-hdl changes were made; these are observations for its authors.

| # | Observation | Workaround here |
|---|---|---|
| T1 | The static subset rejects 4-state types, and `chi_types_pkg` enums are `logic`-based for RTL | `chi_types_pkg` uses `` `CHI_LOGIC ``: `bit` when `FW_FORMAL` is defined, `logic` otherwise. Nothing relies on X |
| T2 | Functions with `output` arguments are rejected | the generator emits `chi_ft_shape()` and `chi_ft_shape_ok()` instead of one function with two outputs |
| T3 | Each file is parsed as its own compilation unit, so a macro defined in one file is not seen in the next (Verilator, by contrast, uses one unit) | the generated package does not use the macro |
| T4 | The default solver is dv-solve, which accepts at most 8 parameters per `define-fun` while the prover emits one per randomized value (§3.2); 0.2.3 answers `unknown` with no reason. With z3 a modest query does not finish | `--solver bitwuzla` |
| T5 | No cover mode, and no per-obligation reachability (F8) | `cover_*` naming, read by `run.py` |
| T6 | A counterexample reports a packed struct as one integer | `show_cex.py` decodes the two structs by layout. A generic, struct-aware decoder belongs in the prover |
| T7 | SVUnit is found at a path relative to the fw-hdl repo, which does not exist when fw-hdl is a package under `packages/` | `run.py` passes SVUnit's files explicitly |
| T8 | It works: packed-struct state threaded through unrolled calls, `case`, `inside`, enums, early `return`, and `std::randomize` of a struct with constraints over its fields all lift without change | — |
| T9 | A replay (`--replay`) of a test whose `randomize()` is inside a macro writes the call at the wrong offset, corrupting the file (here: into a comment above the macro) | values set by hand in a scratch copy |

## 8. Next

1. Two transactions with explicit routing, to bring R1 and the P-credit
   accounting into the proofs.
2. The same pattern for the RN adapter (decide in pure functions, act in
   the class), which would close the loop: a correct RN, Home and SN
   compose into correct flows.
3. Reading B: instantiate the automaton as a monitor (it synthesizes, §3)
   on the back-to-back link cores in SymbiYosys, as F4 planned.
4. The Home's AllowRetry to the SN (§4.11).
5. Report T1–T9 to fw-hdl.
