// The per-transaction flow automaton (design §9 F4): everything chi_flow_check
// checks about ONE transaction, as pure functions over a packed state.
//
//   s = chi_ff_start(r);            // the request
//   s = chi_ff_step(s, m);          // each response or data message
//   s.why                           // the violations of the last call
//   s.done / s.retried, s.shape     // completion, and the flow shape taken
//
// What stays in the class checker is what relates transactions to each
// other: finding the transaction a message belongs to (TxnID, DBID, CompAck
// and ReturnNID aliases), TxnID reuse (R1), P-credits (R8) and quiescence
// (R9). The spec-derived cells come from chi_flow_tables_pkg.
//
// A snoop is a transaction of its own, from the Home to one snoopee, with a
// smaller automaton (R14):
//
//   s = chi_fs_start(q);            // the snoop
//   s = chi_fs_step(s, m);          // each SnpResp or SnpRespData* packet
//
// Synthesizable and 2-state-clean (no queues, strings or classes), so the
// same functions run in simulation inside chi_flow_check, are proven by
// fw-hdl's formal SVUnit flow over message sequences (tests/formal_tl), and
// can be instantiated as an RTL monitor. Rule numbers are chi_flow_check's.
package chi_flow_fsm_pkg;
    import chi_types_pkg::*;
    import chi_flow_tables_pkg::*;
    import chi_coh_rules_pkg::chi_coh_snp_fields_ok;

    // Each function takes the whole message or state and reads the fields
    // that concern it (a read step never looks at BE, ...).
    /* verilator lint_off UNUSEDSIGNAL */

    // One reason per distinct check (chi_flow_check maps each to its rule).
    typedef enum int {
        FF_R2_AFTER_END,        // a message after the transaction ended
        FF_R3_REQ_OPCODE,       // request opcode outside the checked subset
        FF_R3_RSP_CLASS,        // response opcode not of this transaction's class
        FF_R3_DAT_CLASS,        // data opcode not of this transaction's class
        FF_R3_SECOND_COMP,
        FF_R3_NOT_TO_SN,        // a Home sends a Subordinate a snoopable request
        FF_R3_EXCL,             // Excl on a request that cannot be Exclusive
        FF_R4_RECEIPT_ORDER0,   // ReadReceipt for Order=0
        FF_R4_SECOND_RECEIPT,
        FF_R5_DATAID,           // read DataID not expected for the Size
        FF_R5_DATAID_TWICE,
        FF_R5_RESP_DIFFERS,
        FF_R5_SECOND_RSP_SEP,   // a second RespSepData
        FF_R6_SECOND_DBID,
        FF_R6_NO_DBID,          // write data before a DBID
        FF_R6_DATAID,
        FF_R6_DATAID_TWICE,
        FF_R7_ACK_UNEXPECTED,   // CompAck not (yet) permitted
        FF_R7_SECOND_ACK,
        FF_R7_HOME_ACK,         // a Home's request to a Subordinate with ExpCompAck
        FF_R8_RETRY_NOT_ALLOWED,
        FF_R8_RETRY_AFTER_ACCEPT, // RetryAck after a response that accepted it
        FF_R8_RETRY_FIELDS,     // RetryAck with RespErr or Resp not zero
        FF_R10_ORDER,
        FF_R11_NOT_PERMITTED,   // RespErr not permitted for this message
        FF_R11_EXOK_NO_EXCL,
        FF_R11_ACK_NOT_OK,
        FF_R11_OK_AND_EXOK,
        FF_R11_EXOK_AND_NDERR,
        FF_R11_NDERR_PARTIAL,   // NDERR in some read data packets, not all
        FF_R11_SEP_NDERR,       // RespSepData NDERR, a DataSepResp not
        FF_R12_BE_OUTSIDE,
        FF_R12_BE_NOT_FULL,
        FF_R12_CANCEL_NOT_PERMITTED,
        FF_R12_CANCEL_DEVICE,
        FF_R12_CANCEL_BE,
        FF_R12_CANCEL_MIXED,
        FF_R13_DWT_ROUTE,       // a response other than DBIDResp to ReturnNID
        FF_R13_DWT_IGNORED,     // DoDWT=1, but the DBID came from the Home
        FF_R13_DWT_FORBIDDEN,
        FF_R13_NO_SHAPE,
        FF_R13_DMT_FORBIDDEN,
        FF_R13_DMT_EXCL_PASS,   // an Exclusive read that passed used DMT
        FF_R13_EXCL_SEP,        // an Exclusive read with separate responses
        FF_R13_SEP_FORBIDDEN,
        FF_R13_READ_MIXED,      // a read answered by CompData and separate responses
        // K.05: the coherent subset
        FF_R7_ACK_REQUIRED,     // ExpCompAck = 0 where Table B2.8 requires it
        FF_R7_ACK_FORBIDDEN,    // ExpCompAck = 1 where Table B2.8 forbids it
        FF_R6_RESP_DIFFERS,     // CopyBackWriteData packets with different Resp
        FF_R12_CB_I_BE,         // CopyBackWriteData_I with a byte enabled
        FF_R13_CB_COMP_FORBIDDEN, // Comp (no data) to a CopyBack with CAH = 0
        FF_R14_SNP_FIELDS,      // RetToSrc / DoNotGoToSD the snoop may not carry
        FF_R14_RSP_OPCODE,      // a response that does not answer this snoop
        FF_R14_SECOND_RSP,      // a second answer (SnpResp after any answer, or data after a SnpResp)
        FF_R14_MIXED,           // SnpRespData and SnpRespDataPtl packets mixed
        FF_R14_DATAID,
        FF_R14_DATAID_TWICE,
        FF_R14_RESP_DIFFERS,
        FF_R14_BE_NOT_FULL,     // SnpRespData with a byte not enabled
        FF_R14_NDERR_NOT_I,     // NDERR with a cache state other than I
        FF_N_REASONS
    } chi_ff_reason_e;

    typedef bit [FF_N_REASONS-1:0] chi_ff_why_t;

    // The request, as the automaton needs it.
    typedef struct packed {
        chi_req_opcode_e opcode;
        chi_order_e      order;
        bit              exp_comp_ack;
        bit              allow_retry;
        bit              excl;          // Excl (CAH for a CopyBack: B13.10.27, B13.10.28)
        bit              do_dwt;        // DoDWT (only a Home's WriteNoSnp to an SN; else SnpAttr)
        bit              device;        // MemAttr Device
        bit              from_home;     // an HN-to-SN request (else RN-to-HN)
        bit [3:0]        ids_expected;  // DataIDs for Addr/Size on this link (B2.9.4)
        bit [63:0]       window;        // line bytes inside the Size-aligned window
    } chi_ff_req_t;

    // One RSP or DAT message, as the automaton needs it. The from_* flags
    // compare the sender with the request's TgtID / SrcID.
    typedef struct packed {
        bit              is_dat;
        chi_rsp_opcode_e rsp_op;
        chi_dat_opcode_e dat_op;
        chi_resperr_e    resp_err;
        bit [2:0]        resp;          // Resp
        bit [1:0]        data_id;
        bit              from_tgt;
        bit              from_src;
        bit              via_dwt;       // found through ReturnNID (DoDWT)
        chi_nodeid_t     src;
        chi_nodeid_t     home_nid;      // DAT HomeNID
        chi_txnid_t      dbid;          // RSP DBID, DAT DBID
        bit [63:0]       be;            // write data: BE, at line byte positions
        bit [63:0]       cov;           // the line bytes this packet carries
    } chi_ff_msg_t;

    typedef struct packed {
        chi_ff_req_t     r;
        chi_ft_class_e   cls;
        bit [3:0]        ids_seen;
        bit              got_receipt, got_rsp_sep, got_dsr, got_compdata, got_comp, got_dbid, got_ack;
        bit              comb;          // CompDBIDResp
        bit              dmt, dwt;      // data from / to a node other than the target
        chi_nodeid_t     dbid_src;      // who gave the DBID (write data goes there)
        chi_txnid_t      dbid;
        bit              ack_armed;     // a CompAck is permitted, to (ack_tgt, ack_txn)
        chi_nodeid_t     ack_tgt;
        chi_txnid_t      ack_txn;
        bit [2:0]        resp;
        bit              resp_set;
        bit [3:0]        n_dat, n_nderr, n_cancel, n_dsr_ok;
        bit              sep_nderr, seen_ok, seen_exok, seen_nderr;
        bit              cah;           // a CopyBack's CAH
        bit              retried;       // ended by RetryAck
        bit              done;          // completed
        chi_ft_shape_e   shape;         // the shape taken (RN-side, done)
        chi_ff_why_t     why;           // violations of the last call
    } chi_ff_state_t;

    // ---- request ------------------------------------------------------------------
    function automatic chi_ff_state_t chi_ff_start(chi_ff_req_t r);
        chi_ff_state_t s = '0;
        s.r   = r;
        s.cls = chi_ft_class(r.opcode);
        if (s.cls == CHI_FT_NONE) begin
            s.why[FF_R3_REQ_OPCODE] = 1'b1;
            return s;
        end
        // B13.10.28: on a CopyBack the Excl bit is CAH. B13.10.24: DoDWT is
        // the SnpAttr bit except on a Home's write to a Subordinate.
        if (s.cls == CHI_FT_COPYBACK) begin
            s.cah   = r.excl;
            s.r.excl = 1'b0;
        end
        if (!(r.from_home && s.cls == CHI_FT_WRITE)) s.r.do_dwt = 1'b0;
        if (!chi_ft_order_ok(r.opcode, r.order, r.from_home)) s.why[FF_R10_ORDER] = 1'b1;
        if (r.from_home && !chi_ft_to_sn_ok(r.opcode))         s.why[FF_R3_NOT_TO_SN] = 1'b1;
        if (s.r.excl && !chi_ft_excl_ok(r.opcode))             s.why[FF_R3_EXCL] = 1'b1;
        // B2.7.3 Table B2.8. A CopyBack's CompAck follows the Home's choice.
        if (!r.exp_comp_ack && chi_ft_ack_required(r.opcode))  s.why[FF_R7_ACK_REQUIRED] = 1'b1;
        if (r.exp_comp_ack && chi_ft_ack_forbidden(r.opcode))  s.why[FF_R7_ACK_FORBIDDEN] = 1'b1;
        // B2.7.3: a Home does not send a Subordinate CompAck.
        if (r.from_home && r.exp_comp_ack)                     s.why[FF_R7_HOME_ACK] = 1'b1;
        return s;
    endfunction

    // RespErr bookkeeping shared by every message (R11). `result`: the message
    // reports the outcome. B9.1.2's mixing rules apply among those only:
    // DBIDResp and ReadReceipt must be OK (Tables B9.7, B9.2), so counting
    // them would fail every exclusive write and every ordered exclusive read.
    function automatic chi_ff_state_t ff_resperr(chi_ff_state_t s, chi_resperr_e e, bit ok, bit result);
        if (!ok) s.why[FF_R11_NOT_PERMITTED] = 1'b1;
        if (e == CHI_RESPERR_EXOK && !s.r.excl) s.why[FF_R11_EXOK_NO_EXCL] = 1'b1;   // B6.3.1
        if (!result) return s;
        if (e == CHI_RESPERR_OK)    s.seen_ok    = 1'b1;
        if (e == CHI_RESPERR_EXOK)  s.seen_exok  = 1'b1;
        if (e == CHI_RESPERR_NDERR) s.seen_nderr = 1'b1;
        if (s.seen_ok && s.seen_exok)    s.why[FF_R11_OK_AND_EXOK]    = 1'b1;
        if (s.seen_exok && s.seen_nderr) s.why[FF_R11_EXOK_AND_NDERR] = 1'b1;
        return s;
    endfunction

    // A CompAck becomes permitted, to (tgt, txn) (R7).
    function automatic chi_ff_state_t ff_arm(chi_ff_state_t s, chi_nodeid_t tgt, chi_txnid_t txn);
        if (!s.r.exp_comp_ack || s.ack_armed) return s;
        s.ack_armed = 1'b1;
        s.ack_tgt   = tgt;
        s.ack_txn   = txn;
        return s;
    endfunction

    // ---- one message ----------------------------------------------------------------
    function automatic chi_ff_state_t chi_ff_step(chi_ff_state_t s, chi_ff_msg_t m);
        s.why = '0;
        if (s.done || s.retried || s.cls == CHI_FT_NONE) begin
            s.why[FF_R2_AFTER_END] = 1'b1;
            return s;
        end
        if (m.is_dat) s = ff_dat(s, m);
        else          s = ff_rsp(s, m);
        return ff_progress(s);
    endfunction

    function automatic chi_ff_state_t ff_rsp(chi_ff_state_t s, chi_ff_msg_t m);
        chi_rsp_opcode_e op = m.rsp_op;
        if (!chi_ft_rsp_ok(s.cls, op)) begin
            s.why[FF_R3_RSP_CLASS] = 1'b1;
            return s;
        end
        if (op == CHI_RSP_COMP_ACK) begin
            if (!s.ack_armed) begin
                s.why[FF_R7_ACK_UNEXPECTED] = 1'b1;
                return s;
            end
            if (m.resp_err != CHI_RESPERR_OK) s.why[FF_R11_ACK_NOT_OK] = 1'b1;
            if (s.got_ack) s.why[FF_R7_SECOND_ACK] = 1'b1;
            s.got_ack = 1'b1;
            return s;
        end
        if (m.via_dwt && op != CHI_RSP_DBID_RESP) s.why[FF_R13_DWT_ROUTE] = 1'b1;
        if (!m.via_dwt && s.r.do_dwt && op inside {CHI_RSP_DBID_RESP, CHI_RSP_COMP_DBID_RESP})
            s.why[FF_R13_DWT_IGNORED] = 1'b1;
        if (op != CHI_RSP_RETRY_ACK)
            s = ff_resperr(s, m.resp_err, chi_ft_resperr_rsp_ok(s.r.opcode, op, m.resp_err),
                           !(op inside {CHI_RSP_DBID_RESP, CHI_RSP_DBID_RESP_ORD, CHI_RSP_READ_RECEIPT}));
        case (op)
            CHI_RSP_RETRY_ACK: begin
                if (!s.r.allow_retry) s.why[FF_R8_RETRY_NOT_ALLOWED] = 1'b1;
                // B2.10, B2.7.5.1: a RetryAck means "not accepted", so nothing
                // that says it was accepted may come first.
                if (s.got_receipt || s.got_rsp_sep || s.got_compdata || s.got_comp || s.got_dbid ||
                    s.n_dat != 0)
                    s.why[FF_R8_RETRY_AFTER_ACCEPT] = 1'b1;
                // B4.5.4: RespErr and Resp are zero.
                if (m.resp_err != CHI_RESPERR_OK || m.resp != 3'd0) s.why[FF_R8_RETRY_FIELDS] = 1'b1;
                s.retried = 1'b1;
            end
            CHI_RSP_READ_RECEIPT: begin
                if (s.r.order == CHI_ORDER_NONE) s.why[FF_R4_RECEIPT_ORDER0] = 1'b1;
                else if (s.got_receipt)          s.why[FF_R4_SECOND_RECEIPT] = 1'b1;
                s.got_receipt = 1'b1;
            end
            CHI_RSP_RESP_SEP_DATA: begin
                if (s.got_compdata) s.why[FF_R13_READ_MIXED] = 1'b1;
                if (s.got_rsp_sep)  s.why[FF_R5_SECOND_RSP_SEP] = 1'b1;
                s.got_rsp_sep = 1'b1;
                if (m.resp_err == CHI_RESPERR_NDERR) s.sep_nderr = 1'b1;
                if (s.r.order == CHI_ORDER_NONE || s.n_dat != 0) s = ff_arm(s, m.src, m.dbid);
                s.dbid_src = m.src;             // the CompAck target once data arrives
                s.dbid     = m.dbid;
            end
            CHI_RSP_DBID_RESP, CHI_RSP_DBID_RESP_ORD, CHI_RSP_COMP_DBID_RESP: begin
                if (s.got_dbid) s.why[FF_R6_SECOND_DBID] = 1'b1;
                s.got_dbid = 1'b1;
                s.dbid_src = m.src;
                s.dbid     = m.dbid;
                s.dwt      = s.cls == CHI_FT_WRITE && !s.r.from_home && !m.from_tgt;
                if (op == CHI_RSP_COMP_DBID_RESP) begin
                    if (s.got_comp) s.why[FF_R3_SECOND_COMP] = 1'b1;
                    s.got_comp = 1'b1;
                    s.comb     = 1'b1;
                end
                if (s.dwt && !chi_ft_dwt_ok(s.r.order, s.r.exp_comp_ack)) s.why[FF_R13_DWT_FORBIDDEN] = 1'b1;
                // B2.3.2.1: CompAck to the Home, TxnID = the DBID it gave. A
                // CopyBack given CompDBIDResp sends data, not CompAck (B2.3.2.3).
                if (!s.dwt && s.cls == CHI_FT_WRITE) s = ff_arm(s, m.src, m.dbid);
            end
            CHI_RSP_COMP: begin
                if (s.got_comp) s.why[FF_R3_SECOND_COMP] = 1'b1;
                s.got_comp = 1'b1;
                // B2.5.2: a Dataless request's CompAck goes to the Comp's
                // sender with TxnID = its DBID.
                if (s.cls == CHI_FT_DATALESS) s = ff_arm(s, m.src, m.dbid);
                // B2.3.2.3: a CopyBack given Comp sends CompAck, whatever
                // ExpCompAck says; Table B2.13: only with CAH = 1.
                if (s.cls == CHI_FT_COPYBACK) begin
                    if (!chi_ft_cb_comp_ok(s.r.opcode, s.cah)) s.why[FF_R13_CB_COMP_FORBIDDEN] = 1'b1;
                    if (!s.ack_armed) begin
                        s.ack_armed = 1'b1;
                        s.ack_tgt   = m.src;
                        s.ack_txn   = m.dbid;
                    end
                end
            end
            default: ;
        endcase
        return s;
    endfunction

    function automatic chi_ff_state_t ff_dat(chi_ff_state_t s, chi_ff_msg_t m);
        chi_dat_opcode_e op = m.dat_op;
        if (!chi_ft_dat_ok(s.cls, op)) begin
            s.why[FF_R3_DAT_CLASS] = 1'b1;
            return s;
        end
        if (s.cls == CHI_FT_READ) begin
            if (!s.r.ids_expected[m.data_id])  s.why[FF_R5_DATAID] = 1'b1;
            else if (s.ids_seen[m.data_id])    s.why[FF_R5_DATAID_TWICE] = 1'b1;
            s.ids_seen[m.data_id] = 1'b1;
            if (s.resp_set && m.resp != s.resp) s.why[FF_R5_RESP_DIFFERS] = 1'b1;
            s.resp     = m.resp;
            s.resp_set = 1'b1;
            s.n_dat    = s.n_dat + 4'd1;
            if (m.resp_err == CHI_RESPERR_NDERR) s.n_nderr = s.n_nderr + 4'd1;
            s = ff_resperr(s, m.resp_err, chi_ft_resperr_dat_ok(s.r.opcode, op, m.resp_err), 1'b1);
            if (op == CHI_DAT_DATA_SEP_RESP && m.resp_err != CHI_RESPERR_NDERR) s.n_dsr_ok = s.n_dsr_ok + 4'd1;
            if (!s.r.from_home && !m.from_tgt) s.dmt = 1'b1;
            // B2.3.1.2: CompData, or RespSepData and DataSepResp, not both.
            if (op == CHI_DAT_COMP_DATA ? (s.got_rsp_sep || s.got_dsr) : s.got_compdata)
                s.why[FF_R13_READ_MIXED] = 1'b1;
            if (op == CHI_DAT_DATA_SEP_RESP) s.got_dsr = 1'b1;
            if (op == CHI_DAT_COMP_DATA) begin
                s.got_compdata = 1'b1;
                s = ff_arm(s, m.home_nid, m.dbid);
            end else if (s.got_rsp_sep && s.r.order != CHI_ORDER_NONE) begin
                s = ff_arm(s, s.dbid_src, s.dbid);
            end
        end else begin
            bit cancel = (op == CHI_DAT_WRITE_DATA_CANCEL);
            // Home-issued writes: the Home sends the data itself unless DWT.
            bit by_home = s.r.from_home && m.from_src;
            if (!s.got_dbid) s.why[FF_R6_NO_DBID] = 1'b1;
            if (!s.r.ids_expected[m.data_id])  s.why[FF_R6_DATAID] = 1'b1;
            else if (s.ids_seen[m.data_id])    s.why[FF_R6_DATAID_TWICE] = 1'b1;
            s.ids_seen[m.data_id] = 1'b1;
            s = ff_resperr(s, m.resp_err, chi_ft_resperr_dat_ok(s.r.opcode, op, m.resp_err), 1'b0);
            // R12
            if (|(m.be & ~s.r.window)) s.why[FF_R12_BE_OUTSIDE] = 1'b1;
            // B4.7.3: one CopyBackWriteData Resp for the whole line.
            if (s.cls == CHI_FT_COPYBACK) begin
                if (s.resp_set && m.resp != s.resp) s.why[FF_R6_RESP_DIFFERS] = 1'b1;
                s.resp     = m.resp;
                s.resp_set = 1'b1;
            end
            if (cancel) begin
                if (!chi_ft_cancel_ok(s.r.opcode, by_home)) s.why[FF_R12_CANCEL_NOT_PERMITTED] = 1'b1;
                if (s.r.device) s.why[FF_R12_CANCEL_DEVICE] = 1'b1;
                if (|m.be)      s.why[FF_R12_CANCEL_BE]     = 1'b1;
            end else if (s.cls == CHI_FT_COPYBACK && m.resp == 3'd0) begin
                // B2.9.3.1: CopyBackWriteData_I enables no byte.
                if (|m.be) s.why[FF_R12_CB_I_BE] = 1'b1;
            end else if (chi_ft_full_be(s.r.opcode)) begin
                if (|(m.cov & s.r.window & ~m.be)) s.why[FF_R12_BE_NOT_FULL] = 1'b1;
            end
            s.n_dat = s.n_dat + 4'd1;
            if (cancel) s.n_cancel = s.n_cancel + 4'd1;
            if (s.n_cancel != 0 && s.n_cancel != s.n_dat) s.why[FF_R12_CANCEL_MIXED] = 1'b1;
        end
        return s;
    endfunction

    // ---- completion -------------------------------------------------------------------
    function automatic bit chi_ff_complete(chi_ff_state_t s);
        bit c;
        case (s.cls)
            CHI_FT_READ:
                c = s.ids_seen == s.r.ids_expected && (s.got_compdata || s.got_rsp_sep) &&
                    (s.r.order == CHI_ORDER_NONE || s.got_receipt || s.got_rsp_sep);
            CHI_FT_DATALESS:
                c = s.got_comp;
            // B2.3.2.3: CompDBIDResp and the data, or Comp and CompAck.
            CHI_FT_COPYBACK:
                return s.got_comp && (s.comb ? s.ids_seen == s.r.ids_expected : s.got_ack);
            default:
                c = s.got_dbid && s.got_comp && s.ids_seen == s.r.ids_expected;
        endcase
        return c && (!s.r.exp_comp_ack || s.got_ack);
    endfunction

    function automatic chi_ff_state_t ff_progress(chi_ff_state_t s);
        if (s.retried || !chi_ff_complete(s)) return s;
        s.done = 1'b1;
        if (s.cls == CHI_FT_READ && s.n_nderr != 0 && s.n_nderr != s.n_dat) s.why[FF_R11_NDERR_PARTIAL] = 1'b1;
        if (s.sep_nderr && s.n_dsr_ok != 0) s.why[FF_R11_SEP_NDERR] = 1'b1;
        // B6.3.1: an Exclusive read uses no separate responses, on any link.
        if (s.cls == CHI_FT_READ && s.r.excl && (s.got_rsp_sep || s.got_dsr)) s.why[FF_R13_EXCL_SEP] = 1'b1;
        if (s.r.from_home) return s;
        // R13, and the shape for coverage: RN-side transactions only.
        s.shape = chi_ft_shape(s.cls, s.dmt, s.got_rsp_sep, s.dwt, s.comb);
        if (!chi_ft_shape_ok(s.cls, s.dmt, s.got_rsp_sep, s.dwt, s.comb)) begin
            s.why[FF_R13_NO_SHAPE] = 1'b1;
            return s;
        end
        if (s.dmt && !chi_ft_dmt_ok(s.r.order, s.r.exp_comp_ack))         s.why[FF_R13_DMT_FORBIDDEN] = 1'b1;
        if (s.got_rsp_sep && !chi_ft_sep_ok(s.r.order, s.r.exp_comp_ack)) s.why[FF_R13_SEP_FORBIDDEN] = 1'b1;
        // B6.3.1: an Exclusive read that passes does not use DMT.
        if (s.dmt && s.seen_exok) s.why[FF_R13_DMT_EXCL_PASS] = 1'b1;
        return s;
    endfunction

    // ---- snoops (R14) -------------------------------------------------------------
    // The snoop, as the automaton needs it.
    typedef struct packed {
        chi_snp_opcode_e opcode;
        bit              ret_to_src;
        bit              dngsd;         // DoNotGoToSD
        bit [3:0]        ids_expected;  // DataIDs of a whole line on this link (B2.9.4)
    } chi_fs_snp_t;

    typedef struct packed {
        chi_fs_snp_t     q;
        bit              got_rsp;       // a SnpResp
        bit              got_dat;       // SnpRespData* packets
        bit              ptl;           // ... SnpRespDataPtl
        bit [3:0]        ids_seen;
        bit [2:0]        resp;
        bit              resp_set;
        bit              done;
        chi_ff_why_t     why;
    } chi_fs_state_t;

    function automatic chi_fs_state_t chi_fs_start(chi_fs_snp_t q);
        chi_fs_state_t s = '0;
        s.q = q;
        // B4.9 (RetToSrc), B13.10.36 (DoNotGoToSD).
        if (!chi_coh_snp_fields_ok(q.opcode, q.ret_to_src, q.dngsd)) s.why[FF_R14_SNP_FIELDS] = 1'b1;
        return s;
    endfunction

    // One SnpResp, or SnpRespData / SnpRespDataPtl packets for the whole
    // line with one Resp (B4.3, B4.5.2, B2.9.4); RespErr per Table B9.15; an
    // NDERR reports state I (B9.1.3); SnpRespData enables every byte
    // (B2.9.3.3). Any other answer (a forwarding response) is R14.
    function automatic chi_fs_state_t chi_fs_step(chi_fs_state_t s, chi_ff_msg_t m);
        s.why = '0;
        if (s.done) begin
            s.why[FF_R2_AFTER_END] = 1'b1;
            return s;
        end
        if (m.is_dat) begin
            if (!chi_ft_snp_dat_ok(s.q.opcode, m.dat_op)) begin
                s.why[FF_R14_RSP_OPCODE] = 1'b1;
                return s;
            end
            if (s.got_rsp) s.why[FF_R14_SECOND_RSP] = 1'b1;
            if (s.got_dat && s.ptl != (m.dat_op == CHI_DAT_SNP_RESP_DATA_PTL)) s.why[FF_R14_MIXED] = 1'b1;
            if (!s.q.ids_expected[m.data_id]) s.why[FF_R14_DATAID] = 1'b1;
            else if (s.ids_seen[m.data_id])   s.why[FF_R14_DATAID_TWICE] = 1'b1;
            if (s.resp_set && m.resp != s.resp) s.why[FF_R14_RESP_DIFFERS] = 1'b1;
            if (!chi_ft_snp_resperr_dat_ok(m.dat_op, m.resp_err)) s.why[FF_R11_NOT_PERMITTED] = 1'b1;
            if (chi_ft_snp_full_be(m.dat_op) && |(m.cov & ~m.be)) s.why[FF_R14_BE_NOT_FULL] = 1'b1;
            s.got_dat  = 1'b1;
            s.ptl      = m.dat_op == CHI_DAT_SNP_RESP_DATA_PTL;
            s.ids_seen[m.data_id] = 1'b1;
            s.resp     = m.resp;
            s.resp_set = 1'b1;
            s.done     = s.ids_seen == s.q.ids_expected;
        end else begin
            if (!chi_ft_snp_rsp_ok(s.q.opcode, m.rsp_op)) begin
                s.why[FF_R14_RSP_OPCODE] = 1'b1;
                return s;
            end
            if (s.got_dat) s.why[FF_R14_SECOND_RSP] = 1'b1;
            if (!chi_ft_snp_resperr_rsp_ok(m.rsp_op, m.resp_err)) s.why[FF_R11_NOT_PERMITTED] = 1'b1;
            if (m.resp_err == CHI_RESPERR_NDERR && m.resp != 3'd0) s.why[FF_R14_NDERR_NOT_I] = 1'b1;
            s.got_rsp = 1'b1;
            s.done    = 1'b1;
        end
        return s;
    endfunction
    /* verilator lint_on UNUSEDSIGNAL */
endpackage
