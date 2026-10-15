// Requester-side L2 adapter for an RN-F (design §5.2, K.07): the RN-I
// adapter's flows plus the coherent requests of a caching requester, and
// snoops.
//
// Requests (xact()): everything chi_rn_adapter does, and ReadShared,
// ReadClean, ReadUnique, the dataless requests (CleanUnique, MakeUnique,
// Evict, CleanShared, CleanInvalid, MakeInvalid) and the CopyBacks
// (WriteBackFull, WriteCleanFull, WriteEvictFull). A cache that decides its
// CompAck or its CopyBack data itself (fw-ic-chi's chi_rnf_cache) sets
// req.defer_ack / req.defer_cb and sends them with comp_ack() / cb_data().
//
// Snoops: each goes, as it arrives, to the user's chi_snp_handler_if on
// `snp`, in a process of its own; the handler may block (the B4.11.1 hazard
// of a read whose data has partly arrived is the handler's: it knows the
// line, and read_data_first() tells it when a read's first packet is in).
// The answer is checked against the B4.8 snoopee relation (the kit's
// chi_coh_snp_ok) and sent: SnpResp, or SnpRespData with every byte of the
// line (B2.9.3.3). An answer the relation does not permit is counted in
// n_errors and not sent.
class chi_rnf_adapter extends chi_rn_adapter;
    fw_port #(chi_snp_handler_if) snp;
    int unsigned                  n_snoops;

    function new(string name, fw_component parent, chi_link_cfg cfg = null,
                 int unsigned max_outstanding = 64);
        super.new(name, parent, cfg, max_outstanding);
    endfunction

    function void build();
        super.build();
        snp = new("snp", this);
    endfunction

    protected virtual function bit op_ok(chi_req_opcode_e op);
        return chi_is_read(op) || chi_is_write(op) || chi_is_coh_read(op)
            || chi_is_dataless(op) || chi_is_copyback(op);
    endfunction

    protected virtual function void first_data(chi_xact_req_t r, chi_txnid_t id);
        snp.t.read_data_first({r.addr[CHI_ADDR_W_MAX-1:6], 6'b0}, id);
    endfunction

    // ---- snoops ----------------------------------------------------------------------
    virtual task chi_snp(input chi_snp_flit_t f);
        fork serve_snp(f); join_none
    endtask

    local task serve_snp(chi_snp_flit_t f);
        chi_snp_req_t    q;
        chi_snp_result_t a;
        chi_coh_kind_e   k;
        n_snoops++;
        q.opcode     = f.opcode;
        q.addr       = {f.addr[CHI_ADDR_W_MAX-4:3], 6'b0};
        q.ret_to_src = f.ret_to_src;
        q.dngsd      = f.do_not_go_to_sd;
        q.src_id     = f.src_id;
        q.txn_id     = f.txn_id;
        if (!chi_coh_snp_known(f.opcode)) begin
            error($sformatf("snoop %s: not in the first-cut subset", f.opcode.name()));
            return;
        end
        snp.t.snoop(a, q);
        k = a.data ? CHI_CK_SNP_RESP_DATA : CHI_CK_SNP_RESP;
        if (!chi_coh_snp_ok(f.opcode, a.from, f.ret_to_src, f.do_not_go_to_sd, k, a.resp, a.fin)) begin
            error($sformatf("%s @%0h: %s Resp %0b from %s to %s is not permitted (B4.8)",
                            f.opcode.name(), q.addr, a.data ? "SnpRespData" : "SnpResp", a.resp,
                            a.from.name(), a.fin.name()));
            return;
        end
        if (!a.data) begin
            chi_rsp_flit_t r = '0;
            r.tgt_id = f.src_id;
            r.src_id = node_id;
            r.txn_id = f.txn_id;
            r.opcode = CHI_RSP_SNP_RESP;
            r.resp   = a.resp;
            chi.t.rsp(r);
        end else begin
            logic [1:0] ids[$];
            chi_data_ids(ids, q.addr, 3'd6, cfg.data_w);
            foreach (ids[i]) begin
                chi_dat_flit_t d;
                d = '0;
                d.tgt_id  = f.src_id;
                d.src_id  = node_id;
                d.txn_id  = f.txn_id;
                d.opcode  = CHI_DAT_SNP_RESP_DATA;
                d.resp    = a.resp;
                d.data_id = ids[i];
                chi_beat_from_line(d, a.line, '1, cfg.data_w);
                chi.t.dat(d);
            end
        end
    endtask
endclass
