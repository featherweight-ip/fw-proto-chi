// Transaction-level proofs of the flow automaton (design §9 F4).
//
// chi_flow_fsm_pkg is the per-transaction part of chi_flow_check, as pure
// functions. These SVUnit tests feed it one request and a sequence of up to
// K response/data messages, all free, and check what it ACCEPTS (no violation
// flagged up to the end of the transaction) against chi_spec_oracle_pkg and
// against facts the test observes itself from the raw messages.
//
// Run dynamically (random samples) and, through fw-hdl's formal SVUnit flow
// (`dfm run fv-tl`), proven for every request and every message sequence of
// length K. A step is one message, not one clock cycle: K = 8 covers the
// longest flow in the subset (a 64-byte read on a 128-bit link with
// RespSepData, ReadReceipt and CompAck), which on pins is tens of cycles of
// flits, credits and link handshakes per transaction.
`include "svunit_defines.svh"

`ifndef FW_SAMPLES
`define FW_SAMPLES 256
`endif

module chi_flow_fsm_unit_test;
    import svunit_pkg::svunit_testcase;
    import chi_types_pkg::*;
    import chi_flow_tables_pkg::*;
    import chi_flow_fsm_pkg::*;
    import chi_spec_oracle_pkg::*;

    string name = "chi_flow_fsm_ut";
    svunit_testcase svunit_ut;

    function void build();
        svunit_ut = new(name);
    endfunction

    task setup();
        svunit_ut.setup();
    endtask

    task teardown();
        svunit_ut.teardown();
    endtask

    // The line bytes a packet with this DataID carries, for the link width
    // that the request's expected DataIDs imply (a 64-byte request: 4 packets
    // on 128 bits, 2 on 256, 1 on 512; B2.9.4).
    function automatic bit [63:0] cov_of(bit [1:0] id, bit [3:0] ids_expected);
        if (ids_expected == 4'b1111) return 64'hffff << (16 * id);
        if (ids_expected == 4'b0101) return 64'hffff_ffff << (16 * id);
        return '1;
    endfunction

    // What the test sees of one message, independently of the automaton.
    typedef struct packed {
        bit any;            // a message was accepted (before this one)
        bit acc;            // an acceptance response or data (not RetryAck)
        bit receipt, rsd, dsr, compdata, ack, dbid, comp, exok;
        bit plain_comp;     // a Comp (not CompDBIDResp)
        bit cb_i_be;        // CopyBackWriteData_I with a byte enabled
        bit dmt, dwt;       // data / DBID from a node other than the target
        bit [3:0] ids;      // DataIDs delivered
        bit early_ack;      // CompAck before the read could be complete enough
        bit wdata_early;    // write data before any DBID
        bit retry_late;     // RetryAck after an acceptance response
        bit rsd_twice;      // a second RespSepData
        bit resperr_bad;    // a RespErr the oracle forbids for the message
        bit foreign;        // a message the oracle says this class cannot carry
        bit [31:0] rsps;    // the RSP opcodes seen
        bit [15:0] dats;    // the DAT opcodes seen
    } obs_t;

    // Observe message m of request r, given what was seen before.
    function automatic obs_t observe(obs_t o, chi_ff_req_t r, chi_ff_msg_t m);
        bit read = spec_is_read(r.opcode);
        bit dl   = spec_is_dataless(r.opcode);
        bit cb   = spec_is_copyback(r.opcode);
        if (m.is_dat) begin
            msg_e k;
            case (m.dat_op)
                CHI_DAT_COMP_DATA:      begin k = M_COMP_DATA; o.compdata = 1; end
                CHI_DAT_DATA_SEP_RESP:  begin k = M_DSR;       o.dsr = 1; end
                CHI_DAT_WRITE_DATA_CANCEL: k = M_WDC;
                CHI_DAT_COPY_BACK_WRITE_DATA: begin
                    k = M_CBWD;
                    if (m.resp == 3'd0 && |m.be) o.cb_i_be = 1;    // B2.9.3.1
                end
                default:                k = M_NCB;
            endcase
            if (!spec_resperr_ok(r.opcode, k, m.resp_err)) o.resperr_bad = 1;
            if (read && !r.from_home && !m.from_tgt) o.dmt = 1;
            if (!read && !o.dbid) o.wdata_early = 1;
            o.ids[m.data_id] = 1'b1;
            o.acc = 1;
        end else begin
            case (m.rsp_op)
                CHI_RSP_RETRY_ACK: begin
                    if (o.acc) o.retry_late = 1;
                    if (m.resp_err != CHI_RESPERR_OK || m.resp != 0) o.resperr_bad = 1;   // B4.5.4
                end
                CHI_RSP_READ_RECEIPT:  begin o.receipt = 1; o.acc = 1; end
                CHI_RSP_RESP_SEP_DATA: begin
                    if (o.rsd) o.rsd_twice = 1;
                    o.rsd = 1; o.acc = 1;
                    if (!spec_resperr_ok(r.opcode, M_RSD, m.resp_err)) o.resperr_bad = 1;
                end
                CHI_RSP_COMP_ACK: begin
                    o.ack = 1;
                    if (read && !o.compdata && !o.rsd) o.early_ack = 1;
                    if ((dl || cb) && !o.plain_comp) o.early_ack = 1;    // B2.3.5, B2.3.2.3
                end
                CHI_RSP_COMP: begin
                    o.comp = 1; o.acc = 1; o.plain_comp = 1;
                    if (!spec_resperr_ok(r.opcode, M_COMP, m.resp_err)) o.resperr_bad = 1;
                end
                CHI_RSP_COMP_DBID_RESP: begin
                    o.comp = 1; o.dbid = 1; o.acc = 1;
                    if (!r.from_home && !m.from_tgt) o.dwt = 1;
                    if (!spec_resperr_ok(r.opcode, M_COMP_DBID, m.resp_err)) o.resperr_bad = 1;
                end
                default: begin                      // DBIDResp, DBIDRespOrd
                    o.dbid = 1; o.acc = 1;
                    if (!r.from_home && !m.from_tgt) o.dwt = 1;
                end
            endcase
        end
        if (m.resp_err == CHI_RESPERR_EXOK) o.exok = 1;
        if (cb ? (m.is_dat ? m.dat_op != CHI_DAT_COPY_BACK_WRITE_DATA : !spec_cb_rsp_ok(m.rsp_op)) :
            dl ? (m.is_dat || !spec_dl_rsp_ok(m.rsp_op)) :
            (m.is_dat ? !spec_dat_in_class(read, m.dat_op) : !spec_rsp_in_class(read, m.rsp_op)))
            o.foreign = 1;
        if (m.is_dat) o.dats[m.dat_op] = 1'b1;
        else          o.rsps[m.rsp_op] = 1'b1;
        o.any = 1;
        return o;
    endfunction

    // A request of the checked subset, for a whole 64-byte line.
    `define FF_REQ(r) \
        `FAIL_UNLESS(std::randomize(r) with { \
            r.opcode inside {CHI_REQ_READ_NO_SNP, CHI_REQ_READ_ONCE, CHI_REQ_WRITE_NO_SNP_FULL, \
                             CHI_REQ_WRITE_NO_SNP_PTL, CHI_REQ_WRITE_UNIQUE_FULL, CHI_REQ_WRITE_UNIQUE_PTL, \
                             CHI_REQ_READ_CLEAN, CHI_REQ_READ_SHARED, CHI_REQ_READ_UNIQUE, \
                             CHI_REQ_CLEAN_UNIQUE, CHI_REQ_MAKE_UNIQUE, CHI_REQ_EVICT, \
                             CHI_REQ_CLEAN_SHARED, CHI_REQ_CLEAN_INVALID, CHI_REQ_MAKE_INVALID, \
                             CHI_REQ_WRITE_BACK_FULL, CHI_REQ_WRITE_CLEAN_FULL, CHI_REQ_WRITE_EVICT_FULL}; \
            r.ids_expected inside {4'b1111, 4'b0101, 4'b0001}; \
            r.window == '1; })

    // One message, while the transaction is open: step the automaton, note
    // whether it flagged anything, and observe the message. Once it has
    // ended the message is all zero and ignored (so a witness stops there).
    `define FF_MSG(m) \
        `FAIL_UNLESS(std::randomize(m) with { (s.done || s.retried) -> m == '0; }) \
        m.cov = cov_of(m.data_id, r.ids_expected); \
        if (!(s.done || s.retried)) begin \
            o = observe(o, r, m); \
            s = chi_ff_step(s, m); \
            if (s.why != '0) clean = 0; \
        end

    // The K-message run every property below is about.
    `define FF_RUN \
        `FF_REQ(r) \
        s = chi_ff_start(r); \
        clean = (s.why == '0); \
        o = '0; \
        `FF_MSG(m0) `FF_MSG(m1) `FF_MSG(m2) `FF_MSG(m3) \
        `FF_MSG(m4) `FF_MSG(m5) `FF_MSG(m6) `FF_MSG(m7)

    `define FF_VARS \
        chi_ff_req_t r; \
        chi_ff_msg_t m0, m1, m2, m3, m4, m5, m6, m7; \
        chi_ff_state_t s; \
        obs_t o; \
        bit clean;

    `SVUNIT_TESTS_BEGIN

    // ---- the tables against the oracle, for every input ----------------------
    `SVTEST(tables_match_spec)
        chi_req_opcode_e op;
        chi_order_e      ord;
        chi_resperr_e    e;
        bit              h, ack;
        repeat (`FW_SAMPLES) begin
            `FAIL_UNLESS(std::randomize(op, ord, e, h, ack) with {
                op inside {CHI_REQ_READ_NO_SNP, CHI_REQ_READ_ONCE, CHI_REQ_WRITE_NO_SNP_FULL,
                           CHI_REQ_WRITE_NO_SNP_PTL, CHI_REQ_WRITE_UNIQUE_FULL, CHI_REQ_WRITE_UNIQUE_PTL}; })
            `FAIL_UNLESS_EQUAL(chi_ft_order_ok(op, ord, h), spec_order_ok(ord, h))
            // DMT and separate responses are judged on RN-to-HN reads, which
            // may not use ReqAccepted: that column is a don't-care (it is
            // also table_teeth.py's two expected survivors).
            if (ord != CHI_ORDER_REQ_ACCEPTED) begin
                `FAIL_UNLESS_EQUAL(chi_ft_dmt_ok(ord, ack), spec_dmt_sep_ok(ord, ack))
                `FAIL_UNLESS_EQUAL(chi_ft_sep_ok(ord, ack), spec_dmt_sep_ok(ord, ack))
            end
            `FAIL_UNLESS_EQUAL(chi_ft_dwt_ok(ord, ack), spec_dwt_ok(ack))
            `FAIL_UNLESS_EQUAL(chi_ft_to_sn_ok(op), spec_to_sn_ok(op))
            `FAIL_UNLESS_EQUAL(chi_ft_excl_ok(op), spec_excl_ok(op))
            if (spec_is_read(op)) begin
                `FAIL_UNLESS_EQUAL(chi_ft_resperr_dat_ok(op, CHI_DAT_COMP_DATA, e), spec_resperr_ok(op, M_COMP_DATA, e))
                `FAIL_UNLESS_EQUAL(chi_ft_resperr_dat_ok(op, CHI_DAT_DATA_SEP_RESP, e), spec_resperr_ok(op, M_DSR, e))
                `FAIL_UNLESS_EQUAL(chi_ft_resperr_rsp_ok(op, CHI_RSP_RESP_SEP_DATA, e), spec_resperr_ok(op, M_RSD, e))
            end else begin
                `FAIL_UNLESS_EQUAL(chi_ft_resperr_rsp_ok(op, CHI_RSP_COMP, e), spec_resperr_ok(op, M_COMP, e))
                `FAIL_UNLESS_EQUAL(chi_ft_resperr_rsp_ok(op, CHI_RSP_COMP_DBID_RESP, e), spec_resperr_ok(op, M_COMP_DBID, e))
                `FAIL_UNLESS_EQUAL(chi_ft_resperr_dat_ok(op, CHI_DAT_NON_COPY_BACK_WRITE_DATA, e), spec_resperr_ok(op, M_NCB, e))
                `FAIL_UNLESS_EQUAL(chi_ft_resperr_dat_ok(op, CHI_DAT_WRITE_DATA_CANCEL, e), spec_resperr_ok(op, M_WDC, e))
                `FAIL_UNLESS_EQUAL(chi_ft_cancel_ok(op, h), spec_cancel_ok(op, h))
                `FAIL_UNLESS_EQUAL(chi_ft_full_be(op), spec_full(op))
            end
        end
    `SVTEST_END

    // ---- what the automaton accepts --------------------------------------------
    // A completed transaction the automaton passed got all its data, and its
    // CompAck exactly when it asked for one (B2.3.1.2, B2.3.2.1, B2.9.4,
    // B2.3.5). A CopyBack moves its data after CompDBIDResp, or sends
    // CompAck after Comp, whatever ExpCompAck says (B2.3.2.3).
    `SVTEST(accepted_is_complete)
        `FF_VARS
        repeat (`FW_SAMPLES) begin
            `FF_RUN
            `FAIL_IF(clean && s.done && !spec_is_dataless(r.opcode) &&
                     !(spec_is_copyback(r.opcode) && !o.dbid) && o.ids != r.ids_expected)
            `FAIL_IF(clean && s.done && (spec_is_dataless(r.opcode) ||
                                         spec_is_copyback(r.opcode) && !o.dbid) && o.ids != 0)
            `FAIL_IF(clean && s.done && r.exp_comp_ack && !o.ack && !spec_is_copyback(r.opcode))
            `FAIL_IF(clean && o.ack && !r.exp_comp_ack && !spec_is_copyback(r.opcode))
            `FAIL_IF(clean && s.done && spec_is_copyback(r.opcode) && (o.dbid ? o.ack : !o.ack))
            `FAIL_IF(clean && s.done && spec_is_read(r.opcode) && !o.compdata && !o.rsd)
            `FAIL_IF(clean && s.done && spec_is_write(r.opcode) && !(o.dbid && o.comp))
            `FAIL_IF(clean && s.done && (spec_is_dataless(r.opcode) || spec_is_copyback(r.opcode)) && !o.comp)
        end
    `SVTEST_END

    // ExpCompAck as Table B2.8 requires or forbids (B2.7.3).
    `SVTEST(accepted_ack_follows_table)
        `FF_VARS
        repeat (`FW_SAMPLES) begin
            `FF_RUN
            `FAIL_IF(clean && spec_ack_required(r.opcode) && !r.exp_comp_ack)
            `FAIL_IF(clean && spec_ack_forbidden(r.opcode) && r.exp_comp_ack)
        end
    `SVTEST_END

    // A CopyBack is answered by Comp only with CAH = 1 (Table B2.13; the
    // request's Excl bit is its CAH, B13.10.28), and its CopyBackWriteData_I
    // enables no byte (B2.9.3.1).
    `SVTEST(accepted_copyback_rules)
        `FF_VARS
        repeat (`FW_SAMPLES) begin
            `FF_RUN
            `FAIL_IF(clean && spec_is_copyback(r.opcode) && o.plain_comp && !spec_cb_comp_ok(r.opcode, r.excl))
            `FAIL_IF(clean && o.cb_i_be)
        end
    `SVTEST_END

    // An ordered RN-side read gets a ReadReceipt or RespSepData (B2.7.5).
    `SVTEST(accepted_ordered_read_has_receipt)
        `FF_VARS
        repeat (`FW_SAMPLES) begin
            `FF_RUN
            `FAIL_IF(clean && s.done && spec_is_read(r.opcode) && !r.from_home &&
                     r.order != CHI_ORDER_NONE && !o.receipt && !o.rsd)
        end
    `SVTEST_END

    // DMT, separate responses and DWT only where Table B2.6 / B2.3 allow
    // (guards on the requester's request: RN-side only); and a Home sends a
    // Subordinate only what it can process (B1.6).
    `SVTEST(accepted_shape_is_permitted)
        `FF_VARS
        repeat (`FW_SAMPLES) begin
            `FF_RUN
            `FAIL_IF(clean && !r.from_home && spec_is_read(r.opcode) && s.done && (o.dmt || o.rsd) &&
                     !spec_dmt_sep_ok(r.order, r.exp_comp_ack))
            `FAIL_IF(clean && r.from_home && !spec_to_sn_ok(r.opcode))
            `FAIL_IF(clean && s.done && spec_is_write(r.opcode) && o.dwt && !spec_dwt_ok(r.exp_comp_ack))
        end
    `SVTEST_END

    // An Exclusive read uses no separate responses, and no DMT if it passes
    // (B6.3.1).
    `SVTEST(accepted_exclusive_read_shape)
        `FF_VARS
        repeat (`FW_SAMPLES) begin
            `FF_RUN
            `FAIL_IF(clean && s.done && spec_is_read(r.opcode) && r.excl && !spec_excl_sep_ok(r.excl) &&
                     (o.rsd || o.dsr))
            `FAIL_IF(clean && s.done && !r.from_home && o.dmt && o.exok)
        end
    `SVTEST_END

    // RespErr: every accepted message carries a value the oracle permits, and
    // EXOK only for an exclusive (B9, B6.3.1).
    `SVTEST(accepted_resperr_is_permitted)
        `FF_VARS
        repeat (`FW_SAMPLES) begin
            `FF_RUN
            `FAIL_IF(clean && o.resperr_bad)
            `FAIL_IF(clean && o.exok && !r.excl)
        end
    `SVTEST_END

    // Excl only on a request that may be Exclusive (B13.10.27).
    `SVTEST(accepted_excl_is_permitted)
        `FF_VARS
        repeat (`FW_SAMPLES) begin
            `FF_RUN
            `FAIL_IF(clean && r.excl && !spec_is_copyback(r.opcode) && !spec_excl_ok(r.opcode))
        end
    `SVTEST_END

    // Ordering inside a transaction: write data only after a DBID; a read's
    // CompAck only after CompData or RespSepData (B2.3.1.2, B2.3.2.1).
    `SVTEST(accepted_order_within_txn)
        `FF_VARS
        repeat (`FW_SAMPLES) begin
            `FF_RUN
            `FAIL_IF(clean && o.wdata_early)
            `FAIL_IF(clean && o.early_ack)
        end
    `SVTEST_END

    // A Home sends a Subordinate no CompAck, and does not ask for one (B2.7.3).
    `SVTEST(accepted_home_has_no_ack)
        `FF_VARS
        repeat (`FW_SAMPLES) begin
            `FF_RUN
            `FAIL_IF(clean && r.from_home && (r.exp_comp_ack || o.ack))
        end
    `SVTEST_END

    // A RetryAck says the request was not accepted, so it cannot follow a
    // response or data that says it was (B2.10, B2.7.5.1).
    `SVTEST(accepted_retry_is_first)
        `FF_VARS
        repeat (`FW_SAMPLES) begin
            `FF_RUN
            `FAIL_IF(clean && o.retry_late)
        end
    `SVTEST_END

    // Every accepted message is one the transaction's class may carry
    // (B2.3.1.2, B2.3.2.1, B2.10).
    `SVTEST(accepted_messages_are_of_the_class)
        `FF_VARS
        repeat (`FW_SAMPLES) begin
            `FF_RUN
            `FAIL_IF(clean && o.foreign)
        end
    `SVTEST_END

    // A read is answered by CompData, or by RespSepData and DataSepResp, not
    // a mix, and each response comes once (B2.3.1.2).
    `SVTEST(accepted_read_is_one_shape)
        `FF_VARS
        repeat (`FW_SAMPLES) begin
            `FF_RUN
            `FAIL_IF(clean && s.done && o.compdata && (o.rsd || o.dsr))
            `FAIL_IF(clean && o.rsd_twice)
        end
    `SVTEST_END

    // The bound is enough: any run whose 8 messages are all accepted has
    // ended by then. A transaction cannot continue after it ends (R2), so no
    // accepted transaction is longer than 8 messages, and every property
    // above, proven for 8, holds for every length.
    `SVTEST(eight_messages_end_every_clean_run)
        `FF_VARS
        repeat (`FW_SAMPLES) begin
            `FF_RUN
            `FAIL_IF(clean && !s.done && !s.retried)
        end
    `SVTEST_END

    // ---- covers ---------------------------------------------------------------------
    // The properties above only mean something if a clean, completed
    // transaction is reachable at all. The prover has no cover mode, so a
    // cover is a test whose FAIL_IF is the goal: its counterexample is the
    // witness, and "proven" means UNREACHABLE. run.py reads cover_* that way
    // and prints each witness as a message sequence. Formal only: in
    // simulation a FAIL_IF that is hit would be a failure.
`ifdef FW_FORMAL
    `define FF_COVER(name, cond) \
        `SVTEST(cover_``name) \
            `FF_VARS \
            repeat (`FW_SAMPLES) begin \
                `FF_RUN \
                `FAIL_IF(cond) \
            end \
        `SVTEST_END

    `FF_COVER(rd_home_compdata, clean && s.done && !r.from_home && s.shape == CHI_FT_RD_HOME_COMPDATA)
    `FF_COVER(rd_home_sep,      clean && s.done && !r.from_home && s.shape == CHI_FT_RD_HOME_SEP)
    `FF_COVER(rd_dmt_compdata,  clean && s.done && !r.from_home && s.shape == CHI_FT_RD_DMT_COMPDATA)
    `FF_COVER(rd_dmt_sep,       clean && s.done && !r.from_home && s.shape == CHI_FT_RD_DMT_SEP)
    `FF_COVER(wr_dbid_comp,     clean && s.done && !r.from_home && s.shape == CHI_FT_WR_DBID_COMP)
    `FF_COVER(wr_compdbid,      clean && s.done && !r.from_home && s.shape == CHI_FT_WR_COMPDBID)
    `FF_COVER(wr_dwt,           clean && s.done && !r.from_home && s.shape == CHI_FT_WR_DWT)
    `FF_COVER(rd_128b_ordered_ack, clean && s.done && !r.from_home && spec_is_read(r.opcode) &&
                                r.ids_expected == 4'b1111 && r.order != CHI_ORDER_NONE && r.exp_comp_ack)
    `FF_COVER(home_read,        clean && s.done && r.from_home && spec_is_read(r.opcode))
    `FF_COVER(home_write,       clean && s.done && r.from_home && spec_is_write(r.opcode))
    `FF_COVER(retried,          clean && s.retried)
    `FF_COVER(write_cancelled,  clean && s.done && s.n_cancel != 0)
    // An exclusive that passes, with a ReadReceipt (which carries OK).
    `FF_COVER(rd_excl_pass_ordered, clean && s.done && !r.from_home && spec_is_read(r.opcode) &&
                                r.excl && o.exok && o.receipt)
    `FF_COVER(wr_excl_pass,     clean && s.done && !r.from_home && spec_is_write(r.opcode) && o.exok)
    // The coherent subset (K.05).
    `FF_COVER(dl_comp,          clean && s.done && !r.from_home && s.shape == CHI_FT_DL_COMP)
    `FF_COVER(dl_comp_ack,      clean && s.done && spec_is_dataless(r.opcode) && o.ack)
    `FF_COVER(cb_data,          clean && s.done && !r.from_home && s.shape == CHI_FT_CB_DATA)
    `FF_COVER(cb_no_data,       clean && s.done && !r.from_home && s.shape == CHI_FT_CB_NO_DATA)
    `FF_COVER(cb_data_i,        clean && s.done && spec_is_copyback(r.opcode) && o.dbid && s.resp == 3'd0)
    `FF_COVER(cb_retried,       clean && s.retried && spec_is_copyback(r.opcode))
    `FF_COVER(coh_read_sep,     clean && s.done && spec_is_coh_read(r.opcode) && o.rsd && o.ack)

    // Every request, and every message a class carries in the tables, in a
    // clean transaction: what the automaton accepts is not narrower than the
    // subset (a cell dropped from the tables makes one of these unreachable).
    `define FF_COVER_REQ(name, op) \
        `FF_COVER(req_``name, clean && s.done && !r.from_home && r.opcode == op)
    `define FF_COVER_RSP(name, read, op) \
        `FF_COVER(name, clean && (s.done || s.retried) && spec_is_read(r.opcode) == read && o.rsps[op])
    `define FF_COVER_DAT(name, read, op) \
        `FF_COVER(name, clean && s.done && spec_is_read(r.opcode) == read && o.dats[op])
    `FF_COVER_REQ(read_no_snp,       CHI_REQ_READ_NO_SNP)
    `FF_COVER_REQ(read_once,         CHI_REQ_READ_ONCE)
    `FF_COVER_REQ(write_no_snp_full, CHI_REQ_WRITE_NO_SNP_FULL)
    `FF_COVER_REQ(write_no_snp_ptl,  CHI_REQ_WRITE_NO_SNP_PTL)
    `FF_COVER_REQ(write_unique_full, CHI_REQ_WRITE_UNIQUE_FULL)
    `FF_COVER_REQ(write_unique_ptl,  CHI_REQ_WRITE_UNIQUE_PTL)
    `FF_COVER_REQ(read_clean,        CHI_REQ_READ_CLEAN)
    `FF_COVER_REQ(read_shared,       CHI_REQ_READ_SHARED)
    `FF_COVER_REQ(read_unique,       CHI_REQ_READ_UNIQUE)
    `FF_COVER_REQ(clean_unique,      CHI_REQ_CLEAN_UNIQUE)
    `FF_COVER_REQ(make_unique,       CHI_REQ_MAKE_UNIQUE)
    `FF_COVER_REQ(evict,             CHI_REQ_EVICT)
    `FF_COVER_REQ(clean_shared,      CHI_REQ_CLEAN_SHARED)
    `FF_COVER_REQ(clean_invalid,     CHI_REQ_CLEAN_INVALID)
    `FF_COVER_REQ(make_invalid,      CHI_REQ_MAKE_INVALID)
    `FF_COVER_REQ(write_back_full,   CHI_REQ_WRITE_BACK_FULL)
    `FF_COVER_REQ(write_clean_full,  CHI_REQ_WRITE_CLEAN_FULL)
    `FF_COVER_REQ(write_evict_full,  CHI_REQ_WRITE_EVICT_FULL)
    `FF_COVER_RSP(rd_read_receipt,   1, CHI_RSP_READ_RECEIPT)
    `FF_COVER_RSP(rd_resp_sep_data,  1, CHI_RSP_RESP_SEP_DATA)
    `FF_COVER_RSP(rd_retry_ack,      1, CHI_RSP_RETRY_ACK)
    `FF_COVER_RSP(rd_comp_ack,       1, CHI_RSP_COMP_ACK)
    `FF_COVER_DAT(rd_comp_data,      1, CHI_DAT_COMP_DATA)
    `FF_COVER_DAT(rd_data_sep_resp,  1, CHI_DAT_DATA_SEP_RESP)
    `FF_COVER_RSP(wr_dbid_resp,      0, CHI_RSP_DBID_RESP)
    `FF_COVER_RSP(wr_dbid_resp_ord,  0, CHI_RSP_DBID_RESP_ORD)
    `FF_COVER_RSP(wr_comp_dbid_resp, 0, CHI_RSP_COMP_DBID_RESP)
    `FF_COVER_RSP(wr_comp,           0, CHI_RSP_COMP)
    `FF_COVER_RSP(wr_retry_ack,      0, CHI_RSP_RETRY_ACK)
    `FF_COVER_RSP(wr_comp_ack,       0, CHI_RSP_COMP_ACK)
    `FF_COVER_DAT(wr_ncb_data,       0, CHI_DAT_NON_COPY_BACK_WRITE_DATA)
    `FF_COVER_DAT(wr_data_cancel,    0, CHI_DAT_WRITE_DATA_CANCEL)
`endif

    `SVUNIT_TESTS_END
endmodule
