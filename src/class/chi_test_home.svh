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
// whether the PCrdGrant goes out before or after the RetryAck. What the Home
// does with the draw, and every field value it decides, comes from the pure
// functions of chi_home_plan_pkg, which tests/formal_tl proves accepted. A
// choice the flow tables forbid for the request is never taken.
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

// The Home's L2 behaviour, without its links (design §5.2): what a
// non-coherent Home does with each request -- serialize per line, take the
// plan of chi_home_plan_pkg, and carry it out, with its own NDERR faults,
// retry with a PCrdGrant, DMT, DWT, separate or combined responses, and the
// CompAck wait. chi_test_home puts it between one RN link and one SN link;
// a system with a network puts it on the network (fw-ic-chi's chi_hn_nc).
//
// A subclass says where messages go and what to choose:
//   to_rn_rsp / to_rn_dat     send to the requester (TgtID is set)
//   to_sn_req / to_sn_dat     send to the Subordinate (TgtID = sn_of(req))
//   sn_of(req)                the Subordinate that serves a request
//   draw(...)                 this request's choices: the plan's draw, and
//                             whether the PCrdGrant precedes the RetryAck
//                             and how long after it comes
// and feeds it what arrives: req_in() for each request addressed to the
// Home, rsp_in() and dat_in() for each response and data message (each
// returns at once; a request is served by its own process).
virtual class chi_home_core extends fw_component;
    chi_link_cfg     cfg;
    chi_nodeid_t     home_id = 2;
    int unsigned     n_errors;
    int unsigned     n_retries;

    protected chi_id_pool    m_hids;
    protected chi_resperr_e  m_faults[chi_addr_t];
    protected chi_txn_inbox  m_htx[chi_txnid_t];
    protected chi_line_lock  m_lines = new();

    function new(string name, fw_component parent, chi_link_cfg cfg = null);
        super.new(name, parent);
        this.cfg = cfg;
        if (this.cfg == null) this.cfg = new();
        m_hids   = new(256);
    endfunction

    pure virtual task to_rn_rsp(chi_rsp_flit_t f);
    pure virtual task to_rn_dat(chi_dat_flit_t f);
    pure virtual task to_sn_req(chi_req_flit_t f);
    pure virtual task to_sn_dat(chi_dat_flit_t f);
    pure virtual function chi_nodeid_t sn_of(chi_req_flit_t f);
    pure virtual function void draw(output chi_hp_draw_t d, output bit pcrd_first,
                                    output int unsigned pcrd_delay, input chi_req_flit_t f);

    // The Home answers requests to this line with e itself (OK clears it).
    // An error only: EXOK is the result of an exclusive, not a fault.
    function void set_error(chi_addr_t addr, chi_resperr_e e);
        if (e == CHI_RESPERR_EXOK) error("set_error: EXOK is not an error");
        else if (e == CHI_RESPERR_OK) m_faults.delete(chi_line_lock::line_of(addr));
        else                     m_faults[chi_line_lock::line_of(addr)] = e;
    endfunction

    function void clear_errors();
        m_faults.delete();
    endfunction

    protected function chi_resperr_e fault_at(chi_addr_t addr);
        chi_addr_t la = chi_line_lock::line_of(addr);
        return m_faults.exists(la) ? m_faults[la] : CHI_RESPERR_OK;
    endfunction

    virtual function void error(string msg);
        n_errors++;
        $display("%0t %s %s: ERROR %s", $time, home_kind(), get_full_name(), msg);
    endfunction

    virtual function string home_kind(); return "chi_home"; endfunction

    // ---- inbound (never blocks) ------------------------------------------------
    // The line ticket is taken on arrival: same-line requests are served in
    // arrival order (the Home's point-of-serialization duty). So is the
    // request's ID towards the SN (its DBID towards the requester), when one
    // is free: requests to different lines may be served at the same time,
    // and IDs taken then would go in the order the simulator runs them.
    task req_in(chi_req_flit_t f);
        int unsigned t = m_lines.ticket(f.addr);
        chi_txnid_t  hid;
        bit          pre = m_hids.try_alloc(hid);
        fork serve(f, t, hid, pre); join_none
    endtask

    function void rsp_in(chi_rsp_flit_t f);
        if (m_htx.exists(f.txn_id)) m_htx[f.txn_id].push_rsp(f);
        else error($sformatf("RSP %s for unknown TxnID 0x%0h", f.opcode.name(), f.txn_id));
    endfunction

    function void dat_in(chi_dat_flit_t f);
        if (m_htx.exists(f.txn_id)) m_htx[f.txn_id].push_dat(f);
        else error($sformatf("DAT %s for unknown TxnID 0x%0h", f.opcode.name(), f.txn_id));
    endfunction

    // ---- building blocks ----------------------------------------------------
    protected function chi_rsp_flit_t rsp_to_rn(chi_req_flit_t f, chi_rsp_opcode_e op);
        chi_rsp_flit_t s = '0;
        s.tgt_id = f.src_id;
        s.src_id = home_id;
        s.txn_id = f.txn_id;
        s.opcode = op;
        return s;
    endfunction

    // Wait until `ib` holds a response with one of the opcodes in ops.
    protected task wait_rsp(chi_txn_inbox ib, output chi_rsp_flit_t s, input chi_rsp_opcode_e ops[$]);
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

    protected task wait_dats(chi_txn_inbox ib, int unsigned n);
        wait (ib.dats.size() >= n);
    endtask

    // The request from the Home to the SN that plan p makes of request f.
    protected function chi_req_flit_t req_to_sn(chi_req_flit_t f, chi_hp_plan_t p, chi_txnid_t hid);
        chi_req_flit_t q = f;
        q.tgt_id = sn_of(f);
        q.src_id = home_id;
        q.txn_id = hid;
        q.opcode = p.sn_op;
        q.order  = p.sn_order;
        q.allow_retry = 1'b1;
        q.pcrd_type   = '0;
        q.exp_comp_ack = 1'b0;
        q.rnid.return_nid      = home_id;
        q.rtxn.return_txn_id   = hid;
        q.sattr.do_dwt         = p.dwt;
        return q;
    endfunction

    // ---- one request ------------------------------------------------------------
    // hid: the request's ID, if one was free on arrival (pre); else taken here.
    task serve(chi_req_flit_t f, int unsigned ticket, chi_txnid_t hid, bit pre);
        chi_hp_draw_t   d;
        bit             pcrd_first;
        int unsigned    pcrd_delay;
        chi_hp_plan_t   plan;
        chi_resperr_e   fault;
        draw(d, pcrd_first, pcrd_delay, f);
        // Held until the request's effect is ordered at the SN: a write until
        // the SN's Comp, a read until the SN has accepted it (ReadReceipt) or
        // returned its data. Later same-line requests wait their turn; a
        // retried request takes its turn too, to keep the ticket order intact.
        m_lines.wait_turn(f.addr, ticket);
        fault = fault_at(f.addr);
        plan  = chi_hp_plan(f.opcode, f.order, f.exp_comp_ack, f.ex.excl, f.allow_retry, fault, d);

        if (plan.retry) begin
            chi_rsp_flit_t ra = rsp_to_rn(f, CHI_RSP_RETRY_ACK);
            chi_rsp_flit_t pg = rsp_to_rn(f, CHI_RSP_PCRD_GRANT);
            pg.txn_id = '0;          // a PCrdGrant is not tied to a transaction
            n_retries++;
            if (pre) m_hids.free(hid);
            m_lines.unlock(f.addr);
            if (pcrd_first) begin
                to_rn_rsp(pg);
                to_rn_rsp(ra);
            end else begin
                to_rn_rsp(ra);
                if (pcrd_delay != 0) tick(pcrd_delay);
                to_rn_rsp(pg);
            end
            return;
        end
        if (!pre) m_hids.alloc(hid);
        if (chi_is_read(f.opcode))        serve_read(f, plan, fault, hid);
        else if (chi_is_write(f.opcode))  serve_write(f, plan, fault, hid);
        else begin
            error($sformatf("unsupported request %s", f.opcode.name()));
            m_hids.free(hid);
        end
    endtask

    task serve_read(chi_req_flit_t f, chi_hp_plan_t p, chi_resperr_e fault, chi_txnid_t hid);
        chi_txn_inbox  ib = new();
        chi_rsp_flit_t s;
        logic [1:0]    ids[$];

        m_htx[hid] = ib;
        chi_data_ids(ids, f.addr, f.sz.s.size, cfg.data_w);
        if (p.receipt) to_rn_rsp(rsp_to_rn(f, CHI_RSP_READ_RECEIPT));

        if (p.local_err) begin
            // Answered here: the right number of packets, data not valid.
            foreach (ids[i]) begin
                chi_dat_flit_t d = '0;
                d.data_id  = ids[i];
                d.resp_err = chi_hp_rd_dat_err(p, fault, CHI_RESPERR_OK);
                ib.push_dat(d);
            end
            m_lines.unlock(f.addr);
        end else if (p.dmt) begin
            // The SN answers the RN directly, and with a ReadReceipt tells
            // the Home it will not be retried.
            chi_req_flit_t q = req_to_sn(f, p, hid);
            q.rnid.return_nid    = f.src_id;
            q.rtxn.return_txn_id = f.txn_id;
            to_sn_req(q);
            wait_rsp(ib, s, '{CHI_RSP_READ_RECEIPT});
            m_lines.unlock(f.addr);
        end else begin
            chi_req_flit_t q = req_to_sn(f, p, hid);
            to_sn_req(q);
            wait_dats(ib, ids.size());
            m_lines.unlock(f.addr);
        end
        if (!p.dmt) begin
            if (p.sep) begin
                chi_rsp_flit_t rs = rsp_to_rn(f, CHI_RSP_RESP_SEP_DATA);
                rs.db.dbid = hid;
                rs.resp    = CHI_RESP_I;
                rs.resp_err = chi_hp_rsd_err(fault);
                to_rn_rsp(rs);
            end
            foreach (ib.dats[i]) begin
                chi_dat_flit_t d = ib.dats[i];
                d.tgt_id        = f.src_id;
                d.src_id        = home_id;
                d.txn_id        = f.txn_id;
                d.hnid.home_nid = home_id;
                d.dbid          = hid;
                d.opcode        = chi_hp_rd_dat_op(p);
                to_rn_dat(d);
            end
        end
        // CompAck goes to the Home with TxnID = the DBID given (hid).
        if (f.exp_comp_ack) wait_rsp(ib, s, '{CHI_RSP_COMP_ACK});
        m_htx.delete(hid);
        m_hids.free(hid);
    endtask

    task serve_write(chi_req_flit_t f, chi_hp_plan_t p, chi_resperr_e fault, chi_txnid_t hid);
        chi_txn_inbox  ib = new();
        chi_rsp_flit_t s, d0, c;
        logic [1:0]    ids[$];
        chi_req_flit_t q;
        bit            sn_comb = 1'b0;
        chi_resperr_e  sn_dbid_err = CHI_RESPERR_OK, sn_comp_err = CHI_RESPERR_OK;

        m_htx[hid] = ib;
        chi_data_ids(ids, f.addr, f.sz.s.size, cfg.data_w);

        if (p.dwt) begin
            // B2.3.2.1 alt 1: the SN asks the RN for the data (DBIDResp to
            // ReturnNID/ReturnTxnID), the RN writes it to the SN, and the
            // SN's Comp comes here.
            q = req_to_sn(f, p, hid);
            q.rnid.return_nid      = f.src_id;
            q.rtxn.return_txn_id   = f.txn_id;
            to_sn_req(q);
            wait_rsp(ib, c, '{CHI_RSP_COMP});
            m_lines.unlock(f.addr);
            s = rsp_to_rn(f, CHI_RSP_COMP);
            s.resp_err = chi_hp_wr_comp_err(p, fault, 1'b0, CHI_RESPERR_OK, c.resp_err);
            to_rn_rsp(s);
            m_htx.delete(hid);
            m_hids.free(hid);
            return;
        end

        // Data request to the RN; the RN's data arrives with TxnID = hid. A
        // CompDBIDResp carries the Home's own error, if it has one.
        s = rsp_to_rn(f, chi_hp_wr_dbid_op(p));
        s.db.dbid = hid;
        s.resp_err = chi_hp_wr_dbid_err(p, fault);
        to_rn_rsp(s);
        wait_dats(ib, ids.size());

        if (!p.local_err) begin
            // Downstream: the same write as a WriteNoSnp to the SN. A cancel
            // from the RN goes on as a cancel.
            q = req_to_sn(f, p, hid);
            to_sn_req(q);
            wait_rsp(ib, d0, '{CHI_RSP_DBID_RESP, CHI_RSP_COMP_DBID_RESP});
            foreach (ib.dats[i]) begin
                chi_dat_flit_t d = ib.dats[i];
                d.tgt_id = sn_of(f);
                d.src_id = home_id;
                d.txn_id = d0.db.dbid;
                to_sn_dat(d);
            end
            sn_comb     = (d0.opcode == CHI_RSP_COMP_DBID_RESP);
            sn_dbid_err = d0.resp_err;
            if (!sn_comb) begin
                wait_rsp(ib, c, '{CHI_RSP_COMP});
                sn_comp_err = c.resp_err;
            end
        end
        m_lines.unlock(f.addr);

        if (!p.comb) begin
            s = rsp_to_rn(f, CHI_RSP_COMP);
            s.resp_err = chi_hp_wr_comp_err(p, fault, sn_comb, sn_dbid_err, sn_comp_err);
            to_rn_rsp(s);
        end
        // CompAck goes to the Home with TxnID = the DBID given (hid).
        if (f.exp_comp_ack) wait_rsp(ib, s, '{CHI_RSP_COMP_ACK});
        m_htx.delete(hid);
        m_hids.free(hid);
    endtask
endclass

class chi_test_home extends chi_home_core implements fw_runnable;
    `FW_CHI_RN_MIRROR_IMP(chi_test_home, rn);   // rn_req, rn_rsp, rn_dat
    `FW_CHI_SN_MIRROR_IMP(chi_test_home, sn);   // sn_rsp, sn_dat

    chi_home_policy  pol;                 // template; copied and randomized per request
    chi_nodeid_t     rn_id   = 1;
    chi_nodeid_t     sn_id   = 3;

    // Routed flits wait here for their link: one queue per outbound channel,
    // drained by its own process, so routing never couples channels.
    local chi_rsp_flit_t m_q_rn_rsp[$];
    local chi_dat_flit_t m_q_rn_dat[$];
    local chi_dat_flit_t m_q_sn_dat[$];

    function new(string name, fw_component parent, chi_link_cfg cfg = null);
        super.new(name, parent, cfg);
        pol      = new();
        add_runnable(this);
    endfunction

    function void build();
        rn = new(this);
        sn = new(this);
    endfunction

    virtual function string home_kind(); return "chi_test_home"; endfunction

    virtual task run();
        fork
            forever begin wait (m_q_rn_rsp.size() != 0); rn.t.rsp(m_q_rn_rsp.pop_front()); end
            forever begin wait (m_q_rn_dat.size() != 0); rn.t.dat(m_q_rn_dat.pop_front()); end
            forever begin wait (m_q_sn_dat.size() != 0); sn.t.dat(m_q_sn_dat.pop_front()); end
        join
    endtask

    // ---- chi_home_core: where messages go, and the policy's draw ---------------
    virtual task to_rn_rsp(chi_rsp_flit_t f); rn.t.rsp(f); endtask
    virtual task to_rn_dat(chi_dat_flit_t f); rn.t.dat(f); endtask
    virtual task to_sn_req(chi_req_flit_t f); sn.t.req(f); endtask
    virtual task to_sn_dat(chi_dat_flit_t f); sn.t.dat(f); endtask
    virtual function chi_nodeid_t sn_of(chi_req_flit_t f); return sn_id; endfunction

    virtual function void draw(output chi_hp_draw_t d, output bit pcrd_first,
                               output int unsigned pcrd_delay, input chi_req_flit_t f);
        chi_home_policy p = new();
        p.retry_pct = pol.retry_pct;
        p.comb_pct  = pol.comb_pct;
        p.dwt_pct   = pol.dwt_pct;
        if (!p.randomize()) error("policy randomization failed");
        d.retry    = p.retry;
        d.dmt      = p.dmt;
        d.sep      = p.sep_rsp;
        d.comb     = p.comb_wr;
        d.dwt      = p.dwt;
        pcrd_first = p.pcrd_first;
        pcrd_delay = p.pcrd_delay;
    endfunction

    // ---- inbound: route or deliver (never blocks) ---------------------------
    task rn_req(input chi_req_flit_t f);
        if (f.tgt_id != home_id) error($sformatf("REQ for node %0d: only the Home takes requests", f.tgt_id));
        else                     req_in(f);
    endtask

    task rn_rsp(input chi_rsp_flit_t f);
        if (f.tgt_id != home_id) error($sformatf("RSP %s from the RN for node %0d", f.opcode.name(), f.tgt_id));
        else                     rsp_in(f);
    endtask

    task rn_dat(input chi_dat_flit_t f);
        if (f.tgt_id == sn_id)          m_q_sn_dat.push_back(f);       // DWT
        else if (f.tgt_id != home_id)   error($sformatf("DAT for node %0d", f.tgt_id));
        else                            dat_in(f);
    endtask

    task sn_rsp(input chi_rsp_flit_t f);
        if (f.tgt_id == rn_id)          m_q_rn_rsp.push_back(f);       // DWT DBIDResp
        else if (f.tgt_id != home_id)   error($sformatf("RSP for node %0d", f.tgt_id));
        else                            rsp_in(f);
    endtask

    task sn_dat(input chi_dat_flit_t f);
        if (f.tgt_id == rn_id)          m_q_rn_dat.push_back(f);       // DMT CompData
        else if (f.tgt_id != home_id)   error($sformatf("DAT for node %0d", f.tgt_id));
        else                            dat_in(f);
    endtask
endclass
