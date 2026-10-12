// A minimal interconnect for tests (design §5.2, P2): one RN link, one SN
// link, and a Home Node between them. Not a coherent HN: it serves the
// non-coherent subset -- ReadNoSnp/ReadOnce, WriteNoSnp*/WriteUnique* -- by
// passing each request through to the SN.
//
// It is also the ROUTER: a flit that arrives with a TgtID that is not the
// Home's goes out on the link of the node it names. That is what lets the SN
// answer the RN directly (DMT CompData) or the RN write to the SN (DWT data).
//
// Which legal flow shape each transaction takes is the policy's choice, made
// per request (chi_home_policy): retry or accept, DMT or not, combined or
// separate read response, DWT or not, CompDBIDResp or DBIDResp + Comp, and
// whether the PCrdGrant goes out before or after the RetryAck. A choice the
// flow tables forbid for the request (chi_ft_dmt_ok, chi_ft_sep_ok,
// chi_ft_dwt_ok) is never taken.
//
// Errors (B9.1.1, B9.1.3): set_error(addr, NDERR) makes the Home itself
// answer requests to that line with NDERR, without going to the SN (which
// B9.1.1 permits) and never with DMT. Errors from the SN are passed back.
class chi_home_policy;
    rand bit          retry;          // answer RetryAck (only if AllowRetry)
    rand bit          pcrd_first;     // PCrdGrant before the RetryAck
    rand bit          dmt;            // read data straight from the SN
    rand bit          sep_rsp;        // RespSepData + DataSepResp
    rand bit          comb_wr;        // CompDBIDResp
    rand bit          dwt;            // write data straight to the SN
    rand int unsigned pcrd_delay;     // cycles from RetryAck to PCrdGrant
    int unsigned      retry_pct  = 0; // probability (%) of retry when allowed
    int unsigned      comb_pct   = 50;
    int unsigned      dwt_pct    = 33;
    constraint c_retry { retry dist {1 := retry_pct, 0 := 100 - retry_pct}; }
    constraint c_comb  { comb_wr dist {1 := comb_pct, 0 := 100 - comb_pct}; }
    constraint c_dwt   { dwt dist {1 := dwt_pct, 0 := 100 - dwt_pct}; }
    constraint c_delay { pcrd_delay inside {[0:8]}; }
endclass

class chi_test_home extends fw_component implements fw_runnable;
    `FW_CHI_RN_MIRROR_IMP(chi_test_home, rn);   // rn_req, rn_rsp, rn_dat
    `FW_CHI_SN_MIRROR_IMP(chi_test_home, sn);   // sn_rsp, sn_dat

    chi_link_cfg     cfg;
    chi_home_policy  pol;                 // template; copied and randomized per request
    chi_nodeid_t     home_id = 2;
    chi_nodeid_t     rn_id   = 1;
    chi_nodeid_t     sn_id   = 3;
    int unsigned     n_errors;
    int unsigned     n_retries;

    local chi_id_pool    m_hids;
    local chi_resperr_e  m_faults[chi_addr_t];
    local chi_txn_inbox  m_htx[chi_txnid_t];
    local chi_line_lock  m_lines = new();

    // Routed flits wait here for their link: one queue per outbound channel,
    // drained by its own process, so routing never couples channels.
    local chi_rsp_flit_t m_q_rn_rsp[$];
    local chi_dat_flit_t m_q_rn_dat[$];
    local chi_dat_flit_t m_q_sn_dat[$];

    function new(string name, fw_component parent, chi_link_cfg cfg = null);
        super.new(name, parent);
        this.cfg = cfg;
        if (this.cfg == null) this.cfg = new();
        pol      = new();
        m_hids   = new(256);
        add_runnable(this);
    endfunction

    function void build();
        rn = new(this);
        sn = new(this);
    endfunction

    // The Home answers requests to this line with e itself (OK clears it).
    function void set_error(chi_addr_t addr, chi_resperr_e e);
        if (e == CHI_RESPERR_OK) m_faults.delete(chi_line_lock::line_of(addr));
        else                     m_faults[chi_line_lock::line_of(addr)] = e;
    endfunction

    function void clear_errors();
        m_faults.delete();
    endfunction

    local function chi_resperr_e fault_at(chi_addr_t addr);
        chi_addr_t la = chi_line_lock::line_of(addr);
        return m_faults.exists(la) ? m_faults[la] : CHI_RESPERR_OK;
    endfunction

    function void error(string msg);
        n_errors++;
        $display("%0t chi_test_home %s: ERROR %s", $time, get_full_name(), msg);
    endfunction

    task run();
        fork
            forever begin wait (m_q_rn_rsp.size() != 0); rn.t.rsp(m_q_rn_rsp.pop_front()); end
            forever begin wait (m_q_rn_dat.size() != 0); rn.t.dat(m_q_rn_dat.pop_front()); end
            forever begin wait (m_q_sn_dat.size() != 0); sn.t.dat(m_q_sn_dat.pop_front()); end
        join
    endtask

    // ---- inbound: route or deliver (never blocks) ---------------------------
    // The line ticket is taken on arrival: same-line requests are served in
    // arrival order (the Home's point-of-serialization duty).
    task rn_req(input chi_req_flit_t f);
        if (f.tgt_id != home_id) begin
            error($sformatf("REQ for node %0d: only the Home takes requests", f.tgt_id));
        end else begin
            int unsigned t = m_lines.ticket(f.addr);
            fork serve(f, t); join_none
        end
    endtask

    task rn_rsp(input chi_rsp_flit_t f);
        if (f.tgt_id != home_id)          error($sformatf("RSP %s from the RN for node %0d", f.opcode.name(), f.tgt_id));
        else if (m_htx.exists(f.txn_id))  m_htx[f.txn_id].push_rsp(f);
        else                              error($sformatf("RSP %s for unknown TxnID 0x%0h", f.opcode.name(), f.txn_id));
    endtask

    task rn_dat(input chi_dat_flit_t f);
        if (f.tgt_id == sn_id)             m_q_sn_dat.push_back(f);       // DWT
        else if (f.tgt_id != home_id)      error($sformatf("DAT for node %0d", f.tgt_id));
        else if (m_htx.exists(f.txn_id))   m_htx[f.txn_id].push_dat(f);
        else                               error($sformatf("DAT %s for unknown DBID 0x%0h", f.opcode.name(), f.txn_id));
    endtask

    task sn_rsp(input chi_rsp_flit_t f);
        if (f.tgt_id == rn_id)             m_q_rn_rsp.push_back(f);       // DWT DBIDResp
        else if (f.tgt_id != home_id)      error($sformatf("RSP for node %0d", f.tgt_id));
        else if (m_htx.exists(f.txn_id))   m_htx[f.txn_id].push_rsp(f);
        else                               error($sformatf("RSP %s for unknown TxnID 0x%0h", f.opcode.name(), f.txn_id));
    endtask

    task sn_dat(input chi_dat_flit_t f);
        if (f.tgt_id == rn_id)             m_q_rn_dat.push_back(f);       // DMT CompData
        else if (f.tgt_id != home_id)      error($sformatf("DAT for node %0d", f.tgt_id));
        else if (m_htx.exists(f.txn_id))   m_htx[f.txn_id].push_dat(f);
        else                               error($sformatf("DAT %s for unknown TxnID 0x%0h", f.opcode.name(), f.txn_id));
    endtask

    // ---- building blocks ----------------------------------------------------
    local function chi_rsp_flit_t rsp_to_rn(chi_req_flit_t f, chi_rsp_opcode_e op);
        chi_rsp_flit_t s = '0;
        s.tgt_id = f.src_id;
        s.src_id = home_id;
        s.txn_id = f.txn_id;
        s.opcode = op;
        return s;
    endfunction

    // Wait until `ib` holds a response with one of the opcodes in ops.
    local task wait_rsp(chi_txn_inbox ib, output chi_rsp_flit_t s, input chi_rsp_opcode_e ops[$]);
        forever begin
            foreach (ib.rsps[i]) begin
                if (ib.rsps[i].opcode inside {ops}) begin
                    s = ib.rsps[i];
                    ib.rsps.delete(i);
                    return;
                end
            end
            begin
                int unsigned n = ib.n_ev;
                wait (ib.n_ev != n);
            end
        end
    endtask

    local task wait_dats(chi_txn_inbox ib, int unsigned n);
        wait (ib.dats.size() >= n);
    endtask

    // A request from the Home to the SN, for the original request f.
    local function chi_req_flit_t req_to_sn(chi_req_flit_t f, chi_req_opcode_e op, chi_txnid_t hid);
        chi_req_flit_t q = f;
        q.tgt_id = sn_id;
        q.src_id = home_id;
        q.txn_id = hid;
        q.opcode = op;
        q.allow_retry = 1'b1;
        q.pcrd_type   = '0;
        q.exp_comp_ack = 1'b0;
        q.rnid.return_nid      = home_id;
        q.rtxn.return_txn_id   = hid;
        q.sattr.do_dwt         = 1'b0;
        return q;
    endfunction

    // ---- one request ------------------------------------------------------------
    task serve(chi_req_flit_t f, int unsigned ticket);
        chi_home_policy p = new();
        p.retry_pct = pol.retry_pct;
        p.comb_pct  = pol.comb_pct;
        p.dwt_pct   = pol.dwt_pct;
        if (!p.randomize()) error("policy randomization failed");

        if (f.allow_retry && p.retry) begin
            chi_rsp_flit_t ra = rsp_to_rn(f, CHI_RSP_RETRY_ACK);
            chi_rsp_flit_t pg = rsp_to_rn(f, CHI_RSP_PCRD_GRANT);
            pg.txn_id = '0;          // a PCrdGrant is not tied to a transaction
            n_retries++;
            m_lines.wait_turn(f.addr, ticket);   // keep the ticket order intact
            m_lines.unlock(f.addr);
            if (p.pcrd_first) begin
                rn.t.rsp(pg);
                rn.t.rsp(ra);
            end else begin
                rn.t.rsp(ra);
                if (p.pcrd_delay != 0) tick(p.pcrd_delay);
                rn.t.rsp(pg);
            end
            return;
        end
        // Held until the request's effect is ordered at the SN: a write until
        // the SN's Comp, a read until the SN has accepted it (ReadReceipt) or
        // returned its data. Later same-line requests wait their turn.
        m_lines.wait_turn(f.addr, ticket);
        if (chi_is_read(f.opcode))        serve_read(f, p);
        else if (chi_is_write(f.opcode))  serve_write(f, p);
        else error($sformatf("unsupported request %s", f.opcode.name()));
    endtask

    task serve_read(chi_req_flit_t f, chi_home_policy p);
        chi_txnid_t    hid;
        chi_txn_inbox  ib = new();
        chi_rsp_flit_t s;
        logic [1:0]    ids[$];
        chi_resperr_e  fault = fault_at(f.addr);
        bit ordered = (f.order != CHI_ORDER_NONE);
        // B9.1.3: no DMT once the interconnect has found an error.
        bit dmt     = p.dmt && chi_ft_dmt_ok(f.order, f.exp_comp_ack) && fault == CHI_RESPERR_OK;
        bit sep     = p.sep_rsp && chi_ft_sep_ok(f.order, f.exp_comp_ack);

        m_hids.alloc(hid);
        m_htx[hid] = ib;
        chi_data_ids(ids, f.addr, f.sz.s.size, cfg.data_w);
        if (ordered) rn.t.rsp(rsp_to_rn(f, CHI_RSP_READ_RECEIPT));

        if (fault != CHI_RESPERR_OK) begin
            // Answered here: the right number of packets, data not valid.
            foreach (ids[i]) begin
                chi_dat_flit_t d = '0;
                d.data_id  = ids[i];
                d.resp_err = fault;
                ib.push_dat(d);
            end
            m_lines.unlock(f.addr);
        end else if (dmt) begin
            // The SN answers the RN directly; a ReadReceipt from the SN tells
            // the Home it will not be retried (Table B2.6).
            chi_req_flit_t q = req_to_sn(f, CHI_REQ_READ_NO_SNP, hid);
            q.rnid.return_nid    = f.src_id;
            q.rtxn.return_txn_id = f.txn_id;
            q.order              = CHI_ORDER_REQ_ACCEPTED;
            sn.t.req(q);
            wait_rsp(ib, s, '{CHI_RSP_READ_RECEIPT});
            m_lines.unlock(f.addr);
        end else begin
            chi_req_flit_t q = req_to_sn(f, CHI_REQ_READ_NO_SNP, hid);
            q.order = CHI_ORDER_NONE;
            sn.t.req(q);
            wait_dats(ib, ids.size());
            m_lines.unlock(f.addr);
        end
        if (!dmt) begin
            if (sep) begin
                chi_rsp_flit_t rs = rsp_to_rn(f, CHI_RSP_RESP_SEP_DATA);
                rs.db.dbid = hid;
                rs.resp    = CHI_RESP_I;
                rs.resp_err = (fault == CHI_RESPERR_NDERR) ? CHI_RESPERR_NDERR : CHI_RESPERR_OK;
                rn.t.rsp(rs);
            end
            foreach (ib.dats[i]) begin
                chi_dat_flit_t d = ib.dats[i];
                d.tgt_id        = f.src_id;
                d.src_id        = home_id;
                d.txn_id        = f.txn_id;
                d.hnid.home_nid = home_id;
                d.dbid          = hid;
                d.opcode        = sep ? CHI_DAT_DATA_SEP_RESP : CHI_DAT_COMP_DATA;
                rn.t.dat(d);
            end
        end
        // CompAck goes to the Home with TxnID = the DBID given (hid).
        if (f.exp_comp_ack) wait_rsp(ib, s, '{CHI_RSP_COMP_ACK});
        m_htx.delete(hid);
        m_hids.free(hid);
    endtask

    task serve_write(chi_req_flit_t f, chi_home_policy p);
        chi_txnid_t    hid;
        chi_txn_inbox  ib = new();
        chi_rsp_flit_t s, d0, c;
        logic [1:0]    ids[$];
        chi_req_flit_t q;
        chi_resperr_e  fault = fault_at(f.addr);
        chi_resperr_e  err   = fault;
        bit            dwt   = p.dwt && chi_ft_dwt_ok(f.order, f.exp_comp_ack) && fault == CHI_RESPERR_OK;
        bit            comb  = p.comb_wr && !dwt;
        chi_req_opcode_e dn_op = chi_is_full_write(f.opcode) ? CHI_REQ_WRITE_NO_SNP_FULL
                                                             : CHI_REQ_WRITE_NO_SNP_PTL;

        m_hids.alloc(hid);
        m_htx[hid] = ib;
        chi_data_ids(ids, f.addr, f.sz.s.size, cfg.data_w);

        if (dwt) begin
            // B2.3.2.1 alt 1: the SN asks the RN for the data (DBIDResp to
            // ReturnNID/ReturnTxnID), the RN writes it to the SN, and the
            // SN's Comp comes here.
            q = req_to_sn(f, dn_op, hid);
            q.order                = CHI_ORDER_NONE;
            q.sattr.do_dwt         = 1'b1;
            q.rnid.return_nid      = f.src_id;
            q.rtxn.return_txn_id   = f.txn_id;
            sn.t.req(q);
            wait_rsp(ib, c, '{CHI_RSP_COMP});
            m_lines.unlock(f.addr);
            s = rsp_to_rn(f, CHI_RSP_COMP);
            s.resp_err = c.resp_err;
            rn.t.rsp(s);
            m_htx.delete(hid);
            m_hids.free(hid);
            return;
        end

        // Data request to the RN; the RN's data arrives with TxnID = hid. A
        // CompDBIDResp carries the Home's own error, if it has one.
        s = rsp_to_rn(f, comb ? CHI_RSP_COMP_DBID_RESP : CHI_RSP_DBID_RESP);
        s.db.dbid = hid;
        if (comb) s.resp_err = fault;
        rn.t.rsp(s);
        wait_dats(ib, ids.size());

        if (fault == CHI_RESPERR_OK) begin
            // Downstream: the same write as a WriteNoSnp to the SN. A cancel
            // from the RN goes on as a cancel.
            q = req_to_sn(f, dn_op, hid);
            q.order = CHI_ORDER_NONE;
            sn.t.req(q);
            wait_rsp(ib, d0, '{CHI_RSP_DBID_RESP, CHI_RSP_COMP_DBID_RESP});
            foreach (ib.dats[i]) begin
                chi_dat_flit_t d = ib.dats[i];
                d.tgt_id = sn_id;
                d.src_id = home_id;
                d.txn_id = d0.db.dbid;
                sn.t.dat(d);
            end
            err = d0.resp_err;
            if (d0.opcode != CHI_RSP_COMP_DBID_RESP) begin
                wait_rsp(ib, c, '{CHI_RSP_COMP});
                err = chi_resperr_worst(err, c.resp_err);
            end
        end
        m_lines.unlock(f.addr);

        if (!comb) begin
            s = rsp_to_rn(f, CHI_RSP_COMP);
            s.resp_err = err;
            rn.t.rsp(s);
        end
        // CompAck goes to the Home with TxnID = the DBID given (hid).
        if (f.exp_comp_ack) wait_rsp(ib, s, '{CHI_RSP_COMP_ACK});
        m_htx.delete(hid);
        m_hids.free(hid);
    endtask
endclass
