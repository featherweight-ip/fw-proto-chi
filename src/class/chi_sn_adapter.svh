// Completer-side L2 adapter for an SN (design §5.2): serves the requests a
// Home sends on an SN link from a target model behind `mem` (chi_xact_if).
//
// Implemented (IHI0050H B2.3.9.1-2, B2.5):
//   * ReadNoSnp: CompData to ReturnNID with TxnID = ReturnTxnID (DMT when the
//     Home set ReturnNID to the requester), HomeNID = the Home, DBID = the
//     Home's TxnID (where a CompAck goes). ReadReceipt to the Home when
//     Order != 0.
//   * WriteNoSnp{Full,Ptl}: DBIDResp + Comp, or CompDBIDResp; with DoDWT the
//     DBIDResp goes to ReturnNID / ReturnTxnID and the Comp to the Home. The
//     data (TxnID = our DBID) is written with its BE; a WriteDataCancel
//     writes nothing and still completes (B2.3.2.1).
//   * Errors (B9): the target's RespErr goes in every CompData packet of a
//     read and in the Comp of a write. A CompDBIDResp is sent before the
//     target is accessed, so it carries OK; a test that wants a write error
//     reported uses separate responses (pol.comb_write_rsp = 0).
//   * Poison (B9.2.1) is stored and returned with the data.
// Every request is served by its own process; the inbound imps never block.
class chi_completer_policy;
    rand bit comb_write_rsp;      // CompDBIDResp rather than DBIDResp + Comp
    rand int unsigned delay;      // cycles before responding
    constraint c_delay { delay inside {[0:3]}; }
endclass

class chi_sn_adapter extends fw_component;
    `FW_CHI_SN_SOCKET_IMP(chi_sn_adapter, chi);
    fw_port #(chi_xact_if) mem;

    chi_link_cfg          cfg;
    chi_completer_policy  pol;
    chi_nodeid_t          node_id = 3;
    bit                   randomize_policy = 1;   // fresh choices per request
    int unsigned          n_errors;

    local chi_id_pool     m_dbids;
    local chi_txn_inbox   m_wr[chi_txnid_t];
    local chi_line_lock   m_lines = new();

    function new(string name, fw_component parent, chi_link_cfg cfg = null);
        super.new(name, parent);
        this.cfg = cfg;
        if (this.cfg == null) this.cfg = new();
        pol      = new();
        m_dbids  = new(64);
    endfunction

    function void build();
        chi = new(this);
        mem = new("mem", this);
    endfunction

    function void error(string msg);
        n_errors++;
        $display("%0t chi_sn_adapter %s: ERROR %s", $time, get_full_name(), msg);
    endfunction

    // The line ticket is taken here, on arrival, so same-line requests are
    // served in the order they arrived; and a write's DBID, when one is free,
    // so DBIDs follow arrival order rather than the order in which requests
    // to different lines happen to be served at one time.
    task chi_req(input chi_req_flit_t f);
        int unsigned t = m_lines.ticket(f.addr);
        chi_txnid_t  dbid = '0;
        bit          pre = (f.opcode != CHI_REQ_READ_NO_SNP) && m_dbids.try_alloc(dbid);
        fork serve(f, t, dbid, pre); join_none
    endtask

    task chi_dat(input chi_dat_flit_t f);
        if (m_wr.exists(f.txn_id)) m_wr[f.txn_id].push_dat(f);
        else error($sformatf("%s for unknown DBID 0x%0h", f.opcode.name(), f.txn_id));
    endtask

    local function chi_xact_req_t to_xact(chi_req_flit_t f);
        chi_xact_req_t x = chi_xact_req_init();
        x.opcode = f.opcode;
        x.addr   = f.addr;
        x.size   = f.sz.s.size;
        x.order  = f.order;
        return x;
    endfunction

    task serve(chi_req_flit_t f, int unsigned ticket, chi_txnid_t dbid, bit pre);
        chi_completer_policy p = pol;
        if (randomize_policy) begin
            p = new();
            void'(p.randomize());
        end
        if (p.delay != 0) tick(p.delay);
        // A write holds its line until memory has it (it may answer
        // CompDBIDResp first); a read holds it until it has read memory.
        m_lines.wait_turn(f.addr, ticket);
        if (f.opcode == CHI_REQ_READ_NO_SNP)                      serve_read(f);
        else if (f.opcode inside {CHI_REQ_WRITE_NO_SNP_FULL,
                                  CHI_REQ_WRITE_NO_SNP_PTL})       serve_write(f, p, dbid, pre);
        else begin
            error($sformatf("unsupported request %s", f.opcode.name()));
            if (pre) m_dbids.free(dbid);
        end
        m_lines.unlock(f.addr);
    endtask

    task serve_read(chi_req_flit_t f);
        chi_xact_rsp_t r;
        logic [1:0]    ids[$];
        mem.t.xact(r, to_xact(f));
        if (f.order != CHI_ORDER_NONE) begin
            chi_rsp_flit_t rr = '0;
            rr.tgt_id = f.src_id;
            rr.src_id = node_id;
            rr.txn_id = f.txn_id;
            rr.opcode = CHI_RSP_READ_RECEIPT;
            chi.t.rsp(rr);
        end
        chi_data_ids(ids, f.addr, f.sz.s.size, cfg.data_w);
        foreach (ids[i]) begin
            chi_dat_flit_t d = '0;
            d.tgt_id        = f.rnid.return_nid;
            d.src_id        = node_id;
            d.txn_id        = f.rtxn.return_txn_id;
            d.hnid.home_nid = f.src_id;
            d.dbid          = f.txn_id;
            d.opcode        = CHI_DAT_COMP_DATA;
            d.resp_err      = r.resp_err;
            d.resp          = CHI_RESP_I;
            d.ccid          = f.addr[5:4];
            d.data_id       = ids[i];
            chi_beat_from_line(d, r.data, '1, cfg.data_w);
            chi_poison_to_beat(d, r.poison, cfg.data_w);
            d.be            = '0;      // inapplicable in CompData (B2.9.3)
            chi.t.dat(d);
        end
    endtask

    task serve_write(chi_req_flit_t f, chi_completer_policy p, chi_txnid_t dbid, bit pre);
        chi_txn_inbox  ib = new();
        chi_rsp_flit_t s = '0;
        logic [1:0]    ids[$];
        chi_xact_req_t x = to_xact(f);
        chi_xact_rsp_t r;
        bit            dwt = f.sattr.do_dwt;
        bit            cancelled = 0;
        logic [63:0]   be = '0;

        if (!pre) m_dbids.alloc(dbid);
        m_wr[dbid] = ib;
        chi_data_ids(ids, f.addr, f.sz.s.size, cfg.data_w);

        // Data request: to the requester under DWT, else to the Home.
        s.tgt_id  = dwt ? f.rnid.return_nid : f.src_id;
        s.txn_id  = dwt ? f.rtxn.return_txn_id : f.txn_id;
        s.src_id  = node_id;
        s.db.dbid = dbid;
        s.opcode  = (p.comb_write_rsp && !dwt) ? CHI_RSP_COMP_DBID_RESP : CHI_RSP_DBID_RESP;
        chi.t.rsp(s);

        wait (ib.dats.size() == ids.size());
        foreach (ib.dats[i]) begin
            if (ib.dats[i].opcode == CHI_DAT_WRITE_DATA_CANCEL) cancelled = 1;
            chi_line_from_beat(x.data, be, ib.dats[i], cfg.data_w, 1'b1);
            chi_poison_from_beat(x.poison, ib.dats[i], cfg.data_w);
        end
        x.be = be;
        r = chi_xact_rsp_init();
        if (!cancelled) mem.t.xact(r, x);

        if (s.opcode != CHI_RSP_COMP_DBID_RESP) begin
            chi_rsp_flit_t c = '0;
            c.tgt_id = f.src_id;
            c.src_id = node_id;
            c.txn_id = f.txn_id;
            c.opcode = CHI_RSP_COMP;
            c.resp_err = r.resp_err;
            chi.t.rsp(c);
        end
        m_wr.delete(dbid);
        m_dbids.free(dbid);
    endtask
endclass
