// Requester-side L2 adapter for an RN-I (design §5.2): turns chi_xact_if
// calls into CHI flows over an RN link socket. Many calls may be in flight
// at once; each blocks only on its own transaction.
//
// Implemented (IHI0050H B2.3.1.2, B2.3.2.1, B2.5, B2.9, B2.10):
//   * ReadNoSnp / ReadOnce: CompData, or RespSepData + DataSepResp, from the
//     Home or (DMT) from the Subordinate; ReadReceipt when Order != 0;
//     CompAck to HomeNID with TxnID = DBID when ExpCompAck.
//   * WriteNoSnp{Full,Ptl} / WriteUnique{Full,Ptl}: DBIDResp (or DBIDRespOrd)
//     plus Comp, or CompDBIDResp; write data to the DBIDResp's SrcID with
//     TxnID = DBID (the Subordinate's under DWT), sent only after the DBID
//     arrives and never waiting for Comp (B2.7). With ExpCompAck, CompAck
//     to the DBID's giver right after the data (B2.3.2.1 alt 3b1).
//     req.cancel sends WriteDataCancel instead, where that is permitted.
//   * Poison (B9.2.1) is carried per 8-byte chunk in both directions.
//   * Retry: RetryAck takes the transaction off the link until a PCrdGrant
//     of the matching PCrdType is banked (it may already have arrived); the
//     request is re-sent with AllowRetry=0 and that PCrdType.
// Inbound flits are queued per transaction by TxnID and never block the
// link. Anything that matches no transaction is counted in n_errors.
//
// The coherent flows of an RN-F (chi_rnf_adapter, K.07) run here too, for
// the opcodes op_ok() admits: ReadShared/ReadClean/ReadUnique as reads; the
// dataless requests (CleanUnique, MakeUnique, Evict, CleanShared,
// CleanInvalid, MakeInvalid) to their Comp, then CompAck if asked; the
// CopyBacks (WriteBackFull, WriteCleanFull, WriteEvictFull) to their
// CompDBIDResp, then CopyBackWriteData with req.cb_resp (B2.3.2.3; Resp I
// sends every byte disabled). req.defer_ack / req.defer_cb return at that
// point instead, keeping the TxnID: the caller sends the CompAck
// (comp_ack()) or the data (cb_data()) when it decides to.
class chi_rn_adapter extends fw_component;
    `FW_CHI_RN_SOCKET_IMP(chi_rn_adapter, chi);   // the RN link
    `FW_CHI_XACT_IMP(chi_rn_adapter, xact);       // what callers use

    chi_link_cfg   cfg;
    chi_nodeid_t   node_id = 1;
    chi_nodeid_t   home_id = 2;        // the target, unless tgt_of() is overridden
    int unsigned   n_errors;

    local chi_id_pool   m_ids;
    local chi_txn_inbox m_txn[chi_txnid_t];
    // P-credits (B2.10). A PCrdGrant may serve any retried request of its
    // type, so when several wait, which one gets it is the adapter's choice.
    // It is made deterministically, whatever the order in which processes
    // run within one time step (as chi_id_pool's): a credit granted at time
    // t, and a request that starts waiting at time t, take part only in
    // decisions made after t; each decision gives the credits there are to
    // the waiting requests with the lowest TxnIDs.
    local realtime      m_pcrd_t[16][$];             // unassigned credits by type: when granted
    local realtime      m_pwait_t[chi_txnid_t];      // waiting requests: since when
    local logic [3:0]   m_pwait_type[chi_txnid_t];
    local bit           m_pgranted[chi_txnid_t];
    local int unsigned  m_pcrd_ev;                   // bumps on every grant and assignment

    function new(string name, fw_component parent, chi_link_cfg cfg = null,
                 int unsigned max_outstanding = 64);
        super.new(name, parent);
        this.cfg = cfg;
        if (this.cfg == null) this.cfg = new();
        m_ids    = new(max_outstanding);
    endfunction

    function void build();
        chi  = new(this);
        xact = new(this);
    endfunction

    function void error(string msg);
        n_errors++;
        $display("%0t chi_rn_adapter %s: ERROR %s", $time, get_full_name(), msg);
    endfunction

    // ---- inbound (never blocks) --------------------------------------------
    task chi_rsp(input chi_rsp_flit_t f);
        if (f.opcode == CHI_RSP_PCRD_GRANT) begin
            m_pcrd_t[f.pcrd_type].push_back($realtime);
            m_pcrd_ev++;
        end else if (m_txn.exists(f.txn_id)) begin
            m_txn[f.txn_id].push_rsp(f);
        end else begin
            error($sformatf("%s for unknown TxnID 0x%0h", f.opcode.name(), f.txn_id));
        end
    endtask

    task chi_dat(input chi_dat_flit_t f);
        if (m_txn.exists(f.txn_id)) m_txn[f.txn_id].push_dat(f);
        else error($sformatf("%s for unknown TxnID 0x%0h", f.opcode.name(), f.txn_id));
    endtask

    virtual task chi_snp(input chi_snp_flit_t f);
        error($sformatf("snoop %s to an RN-I", f.opcode.name()));
    endtask

    // ---- P-credits -----------------------------------------------------------
    // Give the credits granted before now to the requests waiting since
    // before now, lowest TxnID first. The same at any point of a time step.
    local function void assign_pcrd(logic [3:0] ty);
        while (m_pcrd_t[ty].size() != 0 && m_pcrd_t[ty][0] < $realtime) begin
            chi_txnid_t best;
            bit         found = 0;
            foreach (m_pwait_t[id])                       // ascending TxnID
                if (!found && m_pwait_type[id] == ty && !m_pgranted[id] && m_pwait_t[id] < $realtime) begin
                    best  = id;
                    found = 1;
                end
            if (!found) break;
            void'(m_pcrd_t[ty].pop_front());
            m_pgranted[best] = 1;
            m_pcrd_ev++;
        end
    endfunction

    // Wait for a credit of type `ty` for retried request `id`.
    local task take_pcrd(chi_txnid_t id, logic [3:0] ty);
        m_pwait_t[id]    = $realtime;
        m_pwait_type[id] = ty;
        m_pgranted[id]   = 0;
        forever begin
            int unsigned seen = m_pcrd_ev;
            assign_pcrd(ty);
            if (m_pgranted[id]) break;
            // Something from this time step may decide it after now: look
            // again in the next one. Otherwise wait for a grant.
            if (m_pwait_t[id] == $realtime ||
                (m_pcrd_t[ty].size() != 0 && m_pcrd_t[ty][m_pcrd_t[ty].size() - 1] == $realtime))
                #1;
            else
                wait (m_pcrd_ev != seen);
        end
        m_pwait_t.delete(id);
        m_pwait_type.delete(id);
        m_pgranted.delete(id);
    endtask

    // ---- what this adapter sends -----------------------------------------------
    // The opcodes an RN-I sends; chi_rnf_adapter adds the RN-F's.
    protected virtual function bit op_ok(chi_req_opcode_e op);
        return chi_is_read(op) || chi_is_write(op);
    endfunction

    // A read's first data packet has arrived (chi_rnf_adapter tells its user).
    protected virtual function void first_data(chi_xact_req_t r, chi_txnid_t id);
    endfunction

    // ---- the caller's last messages (defer_ack, defer_cb) ---------------------------
    // The CompAck of a transaction xact() returned with defer_ack; frees its TxnID.
    task comp_ack(chi_xact_rsp_t rsp);
        chi_rsp_flit_t a = '0;
        a.tgt_id = rsp.ack_tgt;
        a.src_id = node_id;
        a.txn_id = rsp.ack_txn;
        a.opcode = CHI_RSP_COMP_ACK;
        chi.t.rsp(a);
        m_ids.free(rsp.txn_id);
    endtask

    // The CopyBackWriteData of a CopyBack xact() returned with defer_cb, with
    // Resp `resp` (Resp I: every byte disabled); frees its TxnID.
    task cb_data(chi_xact_rsp_t rsp, chi_xact_req_t r, logic [2:0] resp);
        send_cbdata(r, rsp.ack_tgt, rsp.ack_txn, resp);
        m_ids.free(rsp.txn_id);
    endtask

    local task send_cbdata(chi_xact_req_t r, chi_nodeid_t tgt, chi_txnid_t dbid, logic [2:0] resp);
        logic [1:0] ids[$];
        chi_data_ids(ids, r.addr, r.size, cfg.data_w);
        foreach (ids[i]) begin
            chi_dat_flit_t d;
            d = '0;
            d.tgt_id  = tgt;
            d.src_id  = node_id;
            d.txn_id  = dbid;
            d.opcode  = CHI_DAT_COPY_BACK_WRITE_DATA;
            d.resp    = resp;
            d.ccid    = r.addr[5:4];
            d.data_id = ids[i];
            chi_beat_from_line(d, r.data, (resp == CHI_RESP_I) ? 64'h0 : chi_window_be(r.addr, r.size), cfg.data_w);
            chi_poison_to_beat(d, r.poison, cfg.data_w);
            chi.t.dat(d);
        end
    endtask

    // ---- one transaction ----------------------------------------------------
    // The requester's system address map (IHI0050H B1.4): the Home that
    // serves an address. One Home (home_id) unless a subclass overrides it,
    // as a system with several Home slices does.
    virtual function chi_nodeid_t tgt_of(chi_addr_t addr);
        return home_id;
    endfunction

    function chi_req_flit_t mk_req(chi_xact_req_t r, chi_txnid_t id);
        chi_req_flit_t f = '0;
        f.qos            = r.qos;
        f.tgt_id         = tgt_of(r.addr);
        f.src_id         = node_id;
        f.txn_id         = id;
        f.opcode         = r.opcode;
        f.sz.s.size      = r.size;
        f.addr           = r.addr;
        f.pas            = r.pas;
        f.allow_retry    = 1'b1;
        f.order          = r.order;
        f.mem_attr       = r.mem_attr;
        f.sattr.snp_attr = r.snp_attr;
        f.exp_comp_ack   = r.exp_comp_ack;
        return f;
    endfunction

    // Send the write data for (req) to the node that gave the DBID, then the
    // CompAck if the request asked for one.
    task send_wdata(chi_xact_req_t r, chi_rsp_flit_t dbid_rsp);
        logic [1:0]  ids[$];
        logic [63:0] be = r.be & chi_window_be(r.addr, r.size);
        if (chi_is_full_write(r.opcode)) be = chi_window_be(r.addr, r.size);
        chi_data_ids(ids, r.addr, r.size, cfg.data_w);
        foreach (ids[i]) begin
            chi_dat_flit_t d = '0;
            d.tgt_id  = dbid_rsp.src_id;
            d.src_id  = node_id;
            d.txn_id  = dbid_rsp.db.dbid;
            d.opcode  = r.cancel ? CHI_DAT_WRITE_DATA_CANCEL : CHI_DAT_NON_COPY_BACK_WRITE_DATA;
            d.ccid    = r.addr[5:4];
            d.data_id = ids[i];
            if (!r.cancel) begin                 // a cancel carries no data, BE all 0
                chi_beat_from_line(d, r.data, be, cfg.data_w);
                chi_poison_to_beat(d, r.poison, cfg.data_w);
            end
            chi.t.dat(d);
        end
        if (r.exp_comp_ack) begin
            chi_rsp_flit_t a = '0;
            a.tgt_id = dbid_rsp.src_id;
            a.src_id = node_id;
            a.txn_id = dbid_rsp.db.dbid;
            a.opcode = CHI_RSP_COMP_ACK;
            chi.t.rsp(a);
        end
    endtask

    task xact_xact(output chi_xact_rsp_t rsp, input chi_xact_req_t r);
        chi_txnid_t    id;
        chi_txn_inbox  ib = new();
        chi_req_flit_t f;
        logic [1:0]    ids[$];
        logic [63:0]   got_be;
        int unsigned   seen = 0, n_beats;
        bit            is_rd = chi_is_read(r.opcode) || chi_is_coh_read(r.opcode);
        bit            is_dl = chi_is_dataless(r.opcode);
        bit            is_cb = chi_is_copyback(r.opcode);
        bit            got_receipt, got_rsp, got_comp, got_dbid, compdata, done, retry;
        logic [3:0]    retry_type;
        chi_nodeid_t   home_nid;
        chi_txnid_t    ack_dbid;
        bit            keep_id = 0;

        rsp = chi_xact_rsp_init();
        if (!op_ok(r.opcode)) begin
            error($sformatf("unsupported opcode %s", r.opcode.name()));
            return;
        end
        // Refuse what the flow tables forbid rather than send it.
        if (!chi_ft_order_ok(r.opcode, r.order, 1'b0)) begin
            error($sformatf("Order %s is not permitted from an RN for %s", r.order.name(), r.opcode.name()));
            rsp.resp_err = CHI_RESPERR_NDERR;
            return;
        end
        if (r.cancel && (is_rd || !chi_ft_cancel_ok(r.opcode, 1'b0) || r.mem_attr[CHI_MEMATTR_DEVICE])) begin
            error($sformatf("WriteDataCancel is not permitted for %s here", r.opcode.name()));
            rsp.resp_err = CHI_RESPERR_NDERR;
            return;
        end
        chi_data_ids(ids, r.addr, r.size, cfg.data_w);
        m_ids.alloc(id);
        m_txn[id] = ib;
        f = mk_req(r, id);

        forever begin                                   // one attempt per pass
            got_receipt = 0; got_rsp = 0; got_comp = 0; got_dbid = 0;
            compdata = 0; n_beats = 0; got_be = '0; done = 0; retry = 0;
            chi.t.req(f);
            while (!done && !retry) begin
                wait (ib.n_ev != seen);
                seen = ib.n_ev;
                while (ib.rsps.size() != 0 && !retry) begin
                    chi_rsp_flit_t s = ib.rsps.pop_front();
                    case (s.opcode)
                        CHI_RSP_RETRY_ACK: begin
                            rsp.n_retries++;
                            retry_type = s.pcrd_type;
                            retry      = 1;
                        end
                        CHI_RSP_READ_RECEIPT: got_receipt = 1;
                        CHI_RSP_RESP_SEP_DATA: begin
                            got_rsp      = 1;
                            home_nid     = s.src_id;
                            ack_dbid     = s.db.dbid;
                            rsp.resp     = s.resp;
                            rsp.resp_err = chi_resperr_worst(rsp.resp_err, s.resp_err);
                        end
                        CHI_RSP_DBID_RESP, CHI_RSP_DBID_RESP_ORD: begin
                            if (is_cb || is_dl) begin
                                error($sformatf("unexpected %s for %s", s.opcode.name(), r.opcode.name()));
                                continue;
                            end
                            got_dbid = 1;
                            rsp.resp_err = chi_resperr_worst(rsp.resp_err, s.resp_err);
                            send_wdata(r, s);
                        end
                        CHI_RSP_COMP_DBID_RESP: begin
                            if (is_dl) begin
                                error($sformatf("unexpected %s for %s", s.opcode.name(), r.opcode.name()));
                                continue;
                            end
                            got_dbid = 1;
                            got_comp = 1;
                            rsp.resp_err = chi_resperr_worst(rsp.resp_err, s.resp_err);
                            rsp.ack_tgt  = s.src_id;
                            rsp.ack_txn  = s.db.dbid;
                            if (!is_cb)               send_wdata(r, s);
                            else if (!r.defer_cb)     send_cbdata(r, s.src_id, s.db.dbid, r.cb_resp);
                            else                      keep_id = 1;
                        end
                        CHI_RSP_COMP: begin
                            if (is_cb) begin       // CAH = 1 declines (Table B2.13): not in the first cut
                                error($sformatf("unexpected %s for %s", s.opcode.name(), r.opcode.name()));
                                continue;
                            end
                            got_comp     = 1;
                            rsp.resp     = s.resp;
                            rsp.resp_err = chi_resperr_worst(rsp.resp_err, s.resp_err);
                            home_nid     = s.src_id;
                            ack_dbid     = s.db.dbid;
                        end
                        default: error($sformatf("unexpected %s for %s", s.opcode.name(), r.opcode.name()));
                    endcase
                end
                if (retry) break;
                while (ib.dats.size() != 0) begin
                    chi_dat_flit_t d = ib.dats.pop_front();
                    if (!is_rd || !(d.opcode inside {CHI_DAT_COMP_DATA, CHI_DAT_DATA_SEP_RESP})) begin
                        error($sformatf("unexpected %s for %s", d.opcode.name(), r.opcode.name()));
                        continue;
                    end
                    if (n_beats == 0) first_data(r, id);
                    if (d.opcode == CHI_DAT_COMP_DATA) begin
                        compdata = 1;
                        home_nid = d.hnid.home_nid;
                        ack_dbid = d.dbid;
                        rsp.resp = d.resp;
                    end
                    rsp.resp_err = chi_resperr_worst(rsp.resp_err, d.resp_err);
                    chi_line_from_beat(rsp.data, got_be, d, cfg.data_w, 1'b0);
                    chi_poison_from_beat(rsp.poison, d, cfg.data_w);
                    n_beats++;
                end
                if (is_rd)
                    done = (n_beats == ids.size()) && (compdata || got_rsp) &&
                           (r.order == CHI_ORDER_NONE || got_receipt);
                else if (is_dl)
                    done = got_comp;
                else
                    done = got_dbid && got_comp;
            end
            if (!retry) break;
            // B2.10: re-send only with a credit of the type the RetryAck named
            // (a PCrdGrant may have arrived first and be banked already).
            take_pcrd(id, retry_type);
            f.allow_retry = 1'b0;
            f.pcrd_type   = retry_type;
        end

        if ((is_rd || is_dl) && r.exp_comp_ack) begin
            rsp.ack_tgt = home_nid;
            rsp.ack_txn = ack_dbid;
            if (r.defer_ack) keep_id = 1;
            else begin
                chi_rsp_flit_t a = '0;
                a.tgt_id = home_nid;
                a.src_id = node_id;
                a.txn_id = ack_dbid;
                a.opcode = CHI_RSP_COMP_ACK;
                chi.t.rsp(a);
            end
        end
        rsp.txn_id = id;
        m_txn.delete(id);
        if (!keep_id) m_ids.free(id);
    endtask
endclass
