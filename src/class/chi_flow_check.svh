// Transaction-level flow checker (design §6.4): subscribes to chi_mon_if and
// follows every transaction on every link, from request to completion.
// Covers the subset P2 implements (ReadNoSnp/ReadOnce, WriteNoSnp*,
// WriteUnique*, DMT, DWT, retry, CompAck, WriteDataCancel, RespErr) and the
// first-cut coherent subset (K.05): ReadClean/ReadShared/ReadUnique,
// CleanUnique, MakeUnique, Evict, CleanShared, CleanInvalid, MakeInvalid,
// WriteBackFull/WriteCleanFull/WriteEvictFull, and the non-forwarding snoops
// with their responses. Which cache states the messages may report is not a
// flow rule: chi_coh_rules_pkg holds it, for checkers that know the states.
//
// The spec-derived parts -- which messages a request may carry, the Order
// rules, when DMT/DWT/separate responses are forbidden, the permitted
// RespErr per message, the write-data BE and cancel rules, and the flow
// shapes -- come from chi_flow_tables_pkg, generated from
// tables/chi_flows.yaml (§9 F3). Everything about one transaction is
// chi_flow_fsm_pkg's automaton (§9 F4), the same pure functions the formal
// flow proves over message sequences (tests/formal_tl). What stays here
// relates transactions to each other: which transaction a message belongs
// to, TxnID reuse (R1), P-credits (R8), quiescence (R9), and reporting.
//
// Rules (IHI0050H):
//   R1  a requester never has two outstanding requests with one TxnID, nor
//       a Home two outstanding snoops with one TxnID on a link;
//       except that a Home may reuse the TxnID of a DMT ReadNoSnp to a
//       Subordinate once it has the ReadReceipt (B2.4.2, Table B2.6): the
//       Subordinate's data still goes to the requester, matched by
//       (ReturnNID, ReturnTxnID)
//   R2  every response/data message belongs to an outstanding transaction
//   R3  response and data opcodes are legal for the request (table); a
//       Home sends a Subordinate only Non-snoopable requests (table; B1.6);
//       Excl only on a request that may be Exclusive (table; B13.10.27)
//   R4  ReadReceipt only for a request with Order != 0, at most once
//   R5  read data: exactly the expected packets (DataIDs for Size and
//       Data_Width, B2.9.4), no duplicates, one Resp, one RespSepData; an
//       ordered read gets a ReadReceipt or RespSepData (B2.7.5)
//   R6  write data only after a DBID was given, to the DBID-giver with
//       TxnID = DBID, one packet per expected DataID
//   R7  CompAck only when ExpCompAck, only once permitted (B2.3.1.2: after
//       CompData, or RespSepData [+ DataSepResp if ordered]; B2.3.2.1: after
//       a DBID or Comp; B2.3.5: after Comp), to the Home with TxnID = DBID;
//       never from a Home to a Subordinate, so its requests have
//       ExpCompAck = 0 (B2.7.3); ExpCompAck set where Table B2.8 requires
//       it and clear where it forbids it. A CopyBack sends CompAck after a
//       Comp whatever its ExpCompAck, and never after CompDBIDResp (B2.3.2.3)
//   R8  RetryAck only when AllowRetry = 1, and before any response or
//       data that accepted the request (B2.10, B2.7.5.1); a request with
//       AllowRetry = 0 needs a granted, unused P-credit of its PCrdType
//       (B2.10); RetryAck and PCrdGrant carry RespErr and Resp zero (B4.5.4)
//   R9  at the end, no transaction or snoop is open and no P-credit is
//       unused
//   R10 Order is permitted for the request and the link (table)
//   R11 RespErr: permitted per message (table); EXOK only with Excl
//       (B6.3.1); NDERR in all read data packets or none; RespSepData NDERR
//       means DataSepResp NDERR; no OK with EXOK, no EXOK with NDERR among
//       the result-carrying messages (B9.1.2, B9.1.4)
//   R12 write data: no BE outside the window; every BE in the window for a
//       Full write (a CopyBack's included); WriteDataCancel only where
//       permitted (table), not to Device memory, with BE all 0, and for the
//       whole message; CopyBackWriteData_I with BE all 0 (B2.9.3.1)
//   R13 the flow shape is permitted for the request (DMT, DWT, separate
//       responses; table); a read takes one shape, CompData or separate
//       responses (B2.3.1.2); under DoDWT the DBIDResp goes to ReturnNID;
//       an Exclusive read uses no separate responses, and no DMT if it
//       passes (B6.3.1); a CopyBack with CAH = 0 is not answered by Comp
//       (B2.3.2.3, Table B2.13)
//   R14 a snoop (non-forwarding, table) carries RetToSrc and DoNotGoToSD as
//       B4.9 and B13.10.36 permit; it is answered once: one SnpResp, or
//       SnpRespData / SnpRespDataPtl (not both) for every DataID of the line,
//       one Resp, no data for SnpMakeInvalid (table); SnpRespData enables
//       every byte (B2.9.3.3); an NDERR reports state I (B9.1.3). Its
//       RespErr is R11 (Table B9.15)
// A violation is counted and printed; tests read n_errors. Every completed
// RN-side transaction is classified into a flow shape (coverage).
//
// Unchecked: a request whose opcode has no flow-table entry, a snoop the
// table does not cover (forwarding, stash, DVM), and the forwarding snoop
// responses are outside the subset. They are counted in n_unchecked (per
// opcode in unchecked_hits), not failed, and the messages of an unchecked transaction -- found by its
// requester TxnID, its data target, and any DBID it is given -- are counted
// with it instead of failing R2. P-credits (R8, R9) still apply to an
// unchecked request. A test that must judge everything requires
// n_unchecked == 0.
class chi_flow_check extends fw_component implements chi_mon_if;
    fw_export #(chi_mon_if) in;
    chi_link_cfg            cfg;            // Data_Width of the links checked
    int unsigned            n_errors;
    int unsigned            n_txns_done;
    int unsigned            n_snps_done;
    string                  last_error;
    string                  last_rule;
    int unsigned            rule_hits[string];  // violations per rule
    // Coverage: completed requester-side transactions per flow shape, and
    // how many of them were retried first.
    int unsigned            shape_hits[CHI_FT_N_SHAPES];
    int unsigned            n_retried;
    // Messages outside the checked subset, in total and per "CH Opcode".
    int unsigned            n_unchecked;
    int unsigned            unchecked_hits[string];

    // One tracked transaction: where it lives, and its automaton.
    typedef struct {
        string           link;
        chi_req_flit_t   req;
        chi_nodeid_t     data_tgt;          // where read data goes, with data_txn
        chi_txnid_t      data_txn;
        chi_ff_state_t   ff;
    } txn_t;

    // Outstanding by (link, requester, TxnID); aliases by data target, DBID,
    // CompAck target and (DWT) DBIDResp target.
    local txn_t    m_txn[string];
    local string   m_by_data[string];       // (link, data_tgt, data_txn) -> key
    local string   m_by_dbid[string];       // (link, dbid_src, dbid) -> key
    local string   m_by_ack[string];        // (link, home, dbid) -> key
    local string   m_by_dwt[string];        // (link, return_nid, return_txn) -> key
    local int      m_pcrd[string];          // (link, requester, type) -> granted, unused
    local bit      m_retried[string];       // (link, requester, TxnID) was retried
    local bit      m_was_retried[string];   // key -> its request had been retried
    local int unsigned m_n_retired;         // DMT reads moved off their TxnID (R1)
    local bit      m_unk[string];           // (link, node, TxnID) of an unchecked transaction
    local chi_fs_state_t m_snp[string];     // open snoops by (link, Home, TxnID)

    function new(string name, fw_component parent, chi_link_cfg cfg = null);
        super.new(name, parent);
        this.cfg = cfg;
        if (this.cfg == null) this.cfg = new();
        in = new("in", this, this);
    endfunction

    local function string k3(string l, chi_nodeid_t n, chi_txnid_t t);
        return $sformatf("%s/%0d/%0h", l, n, t);
    endfunction

    function void err(string rule, chi_msg m, string what);
        n_errors++;
        last_rule  = rule;
        rule_hits[rule] = rule_hits.exists(rule) ? rule_hits[rule] + 1 : 1;
        last_error = (m == null) ? $sformatf("%s: %s", rule, what)
                                 : $sformatf("%s: %s [%s]", rule, what, m.sprint());
        $display("%0t chi_flow_check: %s", $time, last_error);
    endfunction

    // The rule a chi_flow_fsm_pkg reason belongs to.
    static function string rule_of(chi_ff_reason_e w);
        case (w)
            FF_R2_AFTER_END: return "R2";
            FF_R6_RESP_DIFFERS: return "R6";
            FF_R7_ACK_REQUIRED, FF_R7_ACK_FORBIDDEN: return "R7";
            FF_R12_CB_I_BE: return "R12";
            FF_R13_CB_COMP_FORBIDDEN: return "R13";
            FF_R14_SNP_FIELDS, FF_R14_RSP_OPCODE, FF_R14_SECOND_RSP, FF_R14_MIXED, FF_R14_DATAID,
            FF_R14_DATAID_TWICE, FF_R14_RESP_DIFFERS, FF_R14_BE_NOT_FULL, FF_R14_NDERR_NOT_I: return "R14";
            FF_R3_REQ_OPCODE, FF_R3_RSP_CLASS, FF_R3_DAT_CLASS, FF_R3_SECOND_COMP,
            FF_R3_NOT_TO_SN, FF_R3_EXCL: return "R3";
            FF_R4_RECEIPT_ORDER0, FF_R4_SECOND_RECEIPT: return "R4";
            FF_R5_DATAID, FF_R5_DATAID_TWICE, FF_R5_RESP_DIFFERS, FF_R5_SECOND_RSP_SEP: return "R5";
            FF_R6_SECOND_DBID, FF_R6_NO_DBID, FF_R6_DATAID, FF_R6_DATAID_TWICE: return "R6";
            FF_R7_ACK_UNEXPECTED, FF_R7_SECOND_ACK, FF_R7_HOME_ACK: return "R7";
            FF_R8_RETRY_NOT_ALLOWED, FF_R8_RETRY_AFTER_ACCEPT, FF_R8_RETRY_FIELDS: return "R8";
            FF_R10_ORDER: return "R10";
            FF_R12_BE_OUTSIDE, FF_R12_BE_NOT_FULL, FF_R12_CANCEL_NOT_PERMITTED,
            FF_R12_CANCEL_DEVICE, FF_R12_CANCEL_BE, FF_R12_CANCEL_MIXED: return "R12";
            FF_R13_DWT_ROUTE, FF_R13_DWT_IGNORED, FF_R13_DWT_FORBIDDEN,
            FF_R13_NO_SHAPE, FF_R13_DMT_FORBIDDEN, FF_R13_DMT_EXCL_PASS, FF_R13_EXCL_SEP, FF_R13_SEP_FORBIDDEN,
            FF_R13_READ_MIXED: return "R13";
            default: return "R11";
        endcase
    endfunction

    // Report each violation the automaton found in its last call.
    local function void report(txn_t t, chi_msg m, string key);
        report_why(t.ff.why, m, key, t.req.opcode.name());
    endfunction

    local function void report_why(chi_ff_why_t why, chi_msg m, string key, string what);
        chi_ff_reason_e w;
        if (why == '0) return;
        w = w.first();
        for (int i = 0; i < FF_N_REASONS; i++) begin
            if (why[w]) err(rule_of(w), m, $sformatf("%s (%s, %s)", w.name(), key, what));
            w = w.next();
        end
    endfunction

    virtual function void observe(chi_msg m);
        case (m.ch)
            CHI_CH_REQ: on_req(m);
            CHI_CH_RSP: on_rsp(m);
            CHI_CH_DAT: on_dat(m);
            default:    on_snp(m);
        endcase
    endfunction

    // Count message m as outside the checked subset.
    local function void unchecked(chi_msg m);
        string k;
        case (m.ch)
            CHI_CH_REQ: k = {"REQ ", m.req.opcode.name()};
            CHI_CH_RSP: k = {"RSP ", m.rsp.opcode.name()};
            CHI_CH_DAT: k = {"DAT ", m.dat.opcode.name()};
            default:    k = {"SNP ", m.snp.opcode.name()};
        endcase
        n_unchecked++;
        unchecked_hits[k] = unchecked_hits.exists(k) ? unchecked_hits[k] + 1 : 1;
    endfunction

    // ---- snoops ---------------------------------------------------------------------
    // The snoopee answers to (SrcID, TxnID) of the snoop. A snoop always
    // concerns a whole line (B4.3), so its data has every DataID of a line.
    local function void on_snp(chi_msg m);
        string       key = k3(m.link, m.snp.src_id, m.snp.txn_id);
        chi_fs_snp_t q;
        logic [1:0]  ids[$];
        if (!chi_ft_snp_known(m.snp.opcode)) begin
            unchecked(m);
            m_unk[key] = 1;
            return;
        end
        if (m_snp.exists(key)) begin
            err("R1", m, "snoop TxnID already outstanding for this Home");
            return;
        end
        if (m_unk.exists(key)) m_unk.delete(key);
        q.opcode     = m.snp.opcode;
        q.ret_to_src = m.snp.ret_to_src;
        q.dngsd      = m.snp.do_not_go_to_sd;
        chi_data_ids(ids, '0, 3'd6, cfg.data_w);
        q.ids_expected = '0;
        foreach (ids[i]) q.ids_expected[ids[i]] = 1'b1;
        m_snp[key] = chi_fs_start(q);
        report_why(m_snp[key].why, m, key, m.snp.opcode.name());
    endfunction

    // Step snoop `key` with a response or data packet.
    local function void snp_step(string key, chi_msg m);
        chi_fs_state_t s = chi_fs_step(m_snp[key], msg_of(m));
        report_why(s.why, m, key, s.q.opcode.name());
        if (s.done) begin
            m_snp.delete(key);
            n_snps_done++;
        end else
            m_snp[key] = s;
    endfunction

    // ---- requests -----------------------------------------------------------------
    local function void on_req(chi_msg m);
        chi_req_flit_t r = m.req;
        string key = k3(m.link, r.src_id, r.txn_id);
        txn_t  t;
        chi_ff_req_t fr;
        logic [1:0] ids[$];

        if (r.opcode == CHI_REQ_PCRD_RETURN) return;
        if (m_txn.exists(key) && released_by_receipt(m_txn[key])) retire(key);
        if (m_txn.exists(key)) begin
            err("R1", m, "TxnID already outstanding for this requester");
            return;
        end
        if (m_unk.exists(key)) m_unk.delete(key);
        if (!r.allow_retry) begin
            string ck = $sformatf("%s/%0d/%0d", m.link, r.src_id, r.pcrd_type);
            if (!m_pcrd.exists(ck) || m_pcrd[ck] <= 0)
                err("R8", m, "AllowRetry=0 without a granted P-credit of its type");
            else
                m_pcrd[ck]--;
        end
        if (chi_ft_class(r.opcode) == CHI_FT_NONE) begin
            unchecked(m);
            m_unk[key] = 1;
            if (m.dir == CHI_DIR_DOWN)
                m_unk[k3(m.link, r.rnid.return_nid, r.rtxn.return_txn_id)] = 1;
            return;
        end
        fr.opcode       = r.opcode;
        fr.order        = r.order;
        fr.exp_comp_ack = r.exp_comp_ack;
        fr.allow_retry  = r.allow_retry;
        fr.excl         = r.ex.excl;
        fr.do_dwt       = r.sattr.do_dwt;
        fr.device       = r.mem_attr[CHI_MEMATTR_DEVICE];
        fr.from_home    = (m.dir == CHI_DIR_DOWN);
        chi_data_ids(ids, r.addr, r.sz.s.size, cfg.data_w);
        fr.ids_expected = '0;
        foreach (ids[i]) fr.ids_expected[ids[i]] = 1'b1;
        fr.window = chi_window_be(r.addr, r.sz.s.size);

        t.link = m.link;
        t.req  = r;
        t.ff   = chi_ff_start(fr);
        // A Home's ReadNoSnp to an SN names where the data goes (DMT or not).
        if (fr.from_home && t.ff.cls == CHI_FT_READ) begin
            t.data_tgt = r.rnid.return_nid;
            t.data_txn = r.rtxn.return_txn_id;
        end else begin
            t.data_tgt = r.src_id;
            t.data_txn = r.txn_id;
        end
        report(t, m, key);
        m_was_retried[key] = m_retried.exists(key);
        if (m_retried.exists(key)) m_retried.delete(key);
        m_txn[key] = t;
        // Data to the requester's TxnID: a read's, or a wrong-class packet to
        // a Dataless request or CopyBack (R3; write data goes to the DBID).
        if (t.ff.cls inside {CHI_FT_READ, CHI_FT_DATALESS, CHI_FT_COPYBACK})
            m_by_data[k3(m.link, t.data_tgt, t.data_txn)] = key;
        if (t.ff.cls == CHI_FT_WRITE && t.ff.r.do_dwt)
            m_by_dwt[k3(m.link, r.rnid.return_nid, r.rtxn.return_txn_id)] = key;
    endfunction

    // A Home's DMT read to a Subordinate whose ReadReceipt has arrived: the
    // Home may reuse its TxnID (B2.4.2: all responses that deallocate the
    // request -- here the ReadReceipt, Table B2.6 -- are in), while the data
    // is still on its way to the requester.
    local function bit released_by_receipt(txn_t t);
        return t.ff.r.from_home && t.ff.cls == CHI_FT_READ && t.ff.got_receipt &&
               t.data_tgt != t.req.src_id;
    endfunction

    // Move transaction `key` off its TxnID: it lives on under a key of its
    // own, still found by its data target.
    local function void retire(string key);
        string nk = $sformatf("%s#%0d", key, m_n_retired++);
        m_txn[nk] = m_txn[key];
        if (m_was_retried.exists(key)) m_was_retried[nk] = m_was_retried[key];
        foreach (m_by_data[k]) if (m_by_data[k] == key) m_by_data[k] = nk;
        foreach (m_by_dbid[k]) if (m_by_dbid[k] == key) m_by_dbid[k] = nk;
        foreach (m_by_ack[k])  if (m_by_ack[k] == key)  m_by_ack[k] = nk;
        foreach (m_by_dwt[k])  if (m_by_dwt[k] == key)  m_by_dwt[k] = nk;
        m_txn.delete(key);
        m_was_retried.delete(key);
    endfunction

    // The automaton's view of a message of transaction t.
    local function chi_ff_msg_t ff_msg(txn_t t, chi_msg m, bit via_dwt);
        chi_ff_msg_t f = msg_of(m);
        f.via_dwt  = via_dwt;
        f.from_tgt = (f.src == t.req.tgt_id);
        f.from_src = (f.src == t.req.src_id);
        return f;
    endfunction

    // A response or data message as the automata see it (no transaction).
    local function chi_ff_msg_t msg_of(chi_msg m);
        chi_ff_msg_t f = '0;
        if (m.ch == CHI_CH_DAT) begin
            chi_dat_flit_t d   = m.dat;
            int unsigned   off = chi_beat_offset(d.data_id);
            f.is_dat   = 1'b1;
            f.dat_op   = d.opcode;
            f.resp_err = d.resp_err;
            f.resp     = d.resp;
            f.data_id  = d.data_id;
            f.src      = d.src_id;
            f.home_nid = d.hnid.home_nid;
            f.dbid     = d.dbid;
            for (int unsigned i = 0; i < cfg.data_w / 8; i++) begin
                f.cov[off + i] = 1'b1;
                f.be[off + i]  = d.be[i];
            end
        end else begin
            chi_rsp_flit_t s = m.rsp;
            f.rsp_op   = s.opcode;
            f.resp_err = s.resp_err;
            f.resp     = s.resp;
            f.src      = s.src_id;
            f.dbid     = s.db.dbid;
        end
        return f;
    endfunction

    // Step transaction `key` with message m, report, and update the aliases.
    local function void step(string key, chi_msg m, bit via_dwt = 0);
        txn_t t = m_txn[key];
        bit   was_armed = t.ff.ack_armed, had_dbid = t.ff.got_dbid;
        chi_nodeid_t dsrc = t.ff.dbid_src;
        chi_txnid_t  dbid = t.ff.dbid;
        t.ff = chi_ff_step(t.ff, ff_msg(t, m, via_dwt));
        report(t, m, key);
        m_txn[key] = t;
        if (!was_armed && t.ff.ack_armed) m_by_ack[k3(t.link, t.ff.ack_tgt, t.ff.ack_txn)] = key;
        if (t.ff.got_dbid && (!had_dbid || dsrc != t.ff.dbid_src || dbid != t.ff.dbid))
            m_by_dbid[k3(t.link, t.ff.dbid_src, t.ff.dbid)] = key;
        if (t.ff.retried) begin
            m_retried[key] = 1;
            drop(key);
        end else if (t.ff.done) begin
            if (!t.ff.r.from_home && t.ff.why[FF_R13_NO_SHAPE] == 1'b0) begin
                shape_hits[t.ff.shape]++;
                if (m_was_retried[key]) n_retried++;
            end
            finish(key);
        end
    endfunction

    // ---- responses ------------------------------------------------------------------
    local function void on_rsp(chi_msg m);
        chi_rsp_flit_t s = m.rsp;
        string key;
        if (s.opcode == CHI_RSP_PCRD_GRANT) begin
            string ck = $sformatf("%s/%0d/%0d", m.link, s.tgt_id, s.pcrd_type);
            // B4.5.4: RespErr and Resp are zero.
            if (s.resp_err != CHI_RESPERR_OK || s.resp != 3'd0)
                err("R8", m, "PCrdGrant with RespErr or Resp not zero");
            if (!m_pcrd.exists(ck)) m_pcrd[ck] = 0;
            m_pcrd[ck]++;
            return;
        end
        // A forwarding response answers a forwarding snoop (unchecked); to a
        // covered snoop it is the wrong answer (R14).
        if (s.opcode inside {CHI_RSP_SNP_RESP, CHI_RSP_SNP_RESP_FWDED}) begin
            key = k3(m.link, s.tgt_id, s.txn_id);
            if (m_snp.exists(key))     snp_step(key, m);
            else if (m_unk.exists(key)) unchecked(m);
            else err("R2", m, "snoop response for no outstanding snoop");
            return;
        end
        if (s.opcode == CHI_RSP_COMP_ACK) begin
            string ak = k3(m.link, s.tgt_id, s.txn_id);
            if (m_by_ack.exists(ak)) step(m_by_ack[ak], m);
            else if (m_unk.exists(ak)) unchecked(m);
            else err("R7", m, "CompAck that no transaction expects (yet)");
            return;
        end
        key = k3(m.link, s.tgt_id, s.txn_id);
        if (m_txn.exists(key)) begin
            step(key, m);
        end else if (m_by_dwt.exists(key)) begin
            step(m_by_dwt[key], m, 1);
        end else if (m_unk.exists(key)) begin
            unchecked(m);
            unk_dbid(m.link, s.src_id, s.opcode, s.db.dbid);
        end else begin
            err("R2", m, "response for no outstanding transaction");
        end
    endfunction

    // An unchecked transaction given a DBID: its CompAck and write data come
    // back to (giver, DBID).
    local function void unk_dbid(string link, chi_nodeid_t src, chi_rsp_opcode_e op, chi_txnid_t dbid);
        if (op inside {CHI_RSP_COMP, CHI_RSP_COMP_DBID_RESP, CHI_RSP_DBID_RESP,
                       CHI_RSP_DBID_RESP_ORD, CHI_RSP_RESP_SEP_DATA})
            m_unk[k3(link, src, dbid)] = 1;
    endfunction

    // ---- data --------------------------------------------------------------------
    local function void on_dat(chi_msg m);
        chi_dat_flit_t d  = m.dat;
        string         dk = k3(m.link, d.tgt_id, d.txn_id);
        bit            rd_hit = m_by_data.exists(dk), wr_hit = m_by_dbid.exists(dk);
        // Find the transaction by where the packet goes, not by its opcode,
        // so a packet of the wrong class is reported as such (R3). Read data
        // goes to (data target, TxnID), write data to (DBID-giver, DBID).
        // Snoop data goes to (Home, snoop TxnID): found by its opcode, since
        // a Home's snoop TxnIDs and DBIDs are separate spaces.
        if (d.opcode inside {CHI_DAT_SNP_RESP_DATA, CHI_DAT_SNP_RESP_DATA_PTL,
                             CHI_DAT_SNP_RESP_DATA_FWDED}) begin
            if (m_snp.exists(dk))       snp_step(dk, m);
            else if (m_unk.exists(dk)) unchecked(m);
            else err("R2", m, "snoop data for no outstanding snoop");
        end else if (rd_hit && wr_hit)
            step(chi_ft_dat_ok(CHI_FT_READ, d.opcode) ? m_by_data[dk] : m_by_dbid[dk], m);
        else if (rd_hit || wr_hit)
            step(rd_hit ? m_by_data[dk] : m_by_dbid[dk], m);
        else if (m_unk.exists(dk)) begin
            unchecked(m);
            // CompData names the Home and DBID its CompAck goes to.
            if (d.opcode == CHI_DAT_COMP_DATA) m_unk[k3(m.link, d.hnid.home_nid, d.dbid)] = 1;
        end else if (chi_ft_dat_ok(CHI_FT_WRITE, d.opcode) || chi_ft_dat_ok(CHI_FT_COPYBACK, d.opcode))
            err("R6", m, "write data before (or without) a DBID from its target");
        else
            err("R2", m, "data for no outstanding transaction");
    endfunction

    local function void drop(string key);
        txn_t t = m_txn[key];
        string dk = k3(t.link, t.data_tgt, t.data_txn);
        if (m_by_data.exists(dk) && m_by_data[dk] == key) m_by_data.delete(dk);
        foreach (m_by_dbid[k]) if (m_by_dbid[k] == key) m_by_dbid.delete(k);
        foreach (m_by_ack[k])  if (m_by_ack[k] == key)  m_by_ack.delete(k);
        foreach (m_by_dwt[k])  if (m_by_dwt[k] == key)  m_by_dwt.delete(k);
        m_txn.delete(key);
        m_was_retried.delete(key);
    endfunction

    local function void finish(string key);
        drop(key);
        n_txns_done++;
    endfunction

    // R9. Call when traffic has stopped; returns the number of violations.
    function int unsigned check_quiescent();
        int unsigned n = 0;
        foreach (m_txn[k]) begin
            n++;
            n_errors++;
            last_rule  = "R9";
            last_error = $sformatf("R9: transaction %s (%s) never completed", k, m_txn[k].req.opcode.name());
            $display("%0t chi_flow_check: %s", $time, last_error);
        end
        foreach (m_snp[k]) begin
            n++;
            n_errors++;
            last_rule  = "R9";
            last_error = $sformatf("R9: snoop %s (%s) never answered", k, m_snp[k].q.opcode.name());
            $display("%0t chi_flow_check: %s", $time, last_error);
        end
        foreach (m_pcrd[k]) if (m_pcrd[k] != 0) begin
            n++;
            n_errors++;
            last_rule  = "R9";
            last_error = $sformatf("R9: %0d unused P-credit(s) at %s", m_pcrd[k], k);
            $display("%0t chi_flow_check: %s", $time, last_error);
        end
        return n;
    endfunction

    function int unsigned n_open(); return m_txn.size() + m_snp.size(); endfunction

    // Goal shapes (chi_ft_shape_goal) not yet seen, by name.
    function void shapes_missing(ref string names[$]);
        chi_ft_shape_e s;
        s = s.first();
        names.delete();
        for (int i = 0; i < CHI_FT_N_SHAPES; i++) begin
            if (chi_ft_shape_goal(s) && shape_hits[s] == 0) names.push_back(s.name());
            s = s.next();
        end
    endfunction

    // Shapes seen that are not goal shapes: the test Home produced a shape
    // the tables say it does not (or the goal is wrong).
    function void shapes_unexpected(ref string names[$]);
        chi_ft_shape_e s;
        s = s.first();
        names.delete();
        for (int i = 0; i < CHI_FT_N_SHAPES; i++) begin
            if (!chi_ft_shape_goal(s) && shape_hits[s] != 0) names.push_back(s.name());
            s = s.next();
        end
    endfunction

    function void reset();
        m_txn.delete(); m_by_data.delete(); m_by_dbid.delete(); m_by_ack.delete();
        m_by_dwt.delete(); m_pcrd.delete(); m_retried.delete(); m_was_retried.delete();
        m_unk.delete(); n_unchecked = 0; unchecked_hits.delete(); m_snp.delete(); n_snps_done = 0;
        n_errors = 0; n_txns_done = 0; last_error = ""; last_rule = ""; rule_hits.delete();
        foreach (shape_hits[i]) shape_hits[i] = 0;
        n_retried = 0;
    endfunction
endclass
