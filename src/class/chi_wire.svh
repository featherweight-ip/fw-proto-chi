// Class-level flit <-> wire-format flit for one link configuration (design
// §4). Field order and widths per IHI0050H B13.9 (Tables B13.6-B13.9), packed
// LSB first; absent optional fields are zero-width. The overlay selection
// (which alias of a shared field is live) needs no logic here: the class
// struct stores aliases as packed unions over the same bits.
//
// For every flit f:  unpack(pack(f)) == cfg.mask(f).
class chi_wire;
    typedef logic [CHI_WIRE_W_MAX-1:0] wire_t;
    typedef logic [CHI_DATA_W_MAX-1:0] field_t;

    // Append `w` bits of v at `pos`.
    static function void put(ref wire_t f, ref int pos, input field_t v, input int w);
        for (int i = 0; i < w; i++) f[pos + i] = v[i];
        pos += w;
    endfunction

    // Take `w` bits at `pos`.
    static function field_t get(input wire_t f, ref int pos, input int w);
        field_t v = '0;
        for (int i = 0; i < w; i++) v[i] = f[pos + i];
        pos += w;
        return v;
    endfunction

    static function void check_w(string ch, int pos, int want);
        if (pos != want)
            $fatal(1, "chi_wire: %s packed to %0d bits, configuration says %0d", ch, pos, want);
    endfunction

    // ---- REQ (Table B13.6)
    static function wire_t pack_req(chi_link_cfg c, chi_req_flit_t r);
        wire_t f = '0; int p = 0; int n = c.node_id_w;
        put(f, p, r.qos, 4);         put(f, p, r.tgt_id, n);       put(f, p, r.src_id, n);
        put(f, p, r.txn_id, 12);     put(f, p, r.rnid, n);         put(f, p, r.flag1, 1);
        put(f, p, r.rtxn, 12);       put(f, p, r.opcode, 7);       put(f, p, r.multi_req, 1);
        put(f, p, r.sz, 6);          put(f, p, r.addr, c.addr_w);  put(f, p, r.pas, 3);
        put(f, p, r.likely_shared, 1); put(f, p, r.allow_retry, 1); put(f, p, r.order, 2);
        put(f, p, r.pcrd_type, 4);   put(f, p, r.mem_attr, 4);     put(f, p, r.sattr, 1);
        put(f, p, r.grp, 8);         put(f, p, r.ex, 1);           put(f, p, r.exp_comp_ack, 1);
        put(f, p, r.tag_op, 2);      put(f, p, r.trace_tag, 1);    put(f, p, r.mpam, c.mpam_w);
        put(f, p, r.pbha, c.pbha ? 4 : 0);
        put(f, p, r.mec, chi_max(c.mecid_w, c.stream_id_w));
        put(f, p, r.sec_sid1, c.sec_sid1 ? 1 : 0);
        put(f, p, r.rsvdc, c.req_rsvdc_w);
        check_w("REQ", p, chi_req_flit_w(c.to_param()));
        return f;
    endfunction

    static function chi_req_flit_t unpack_req(chi_link_cfg c, wire_t f);
        chi_req_flit_t r = '0; int p = 0; int n = c.node_id_w;
        r.qos = get(f, p, 4);        r.tgt_id = get(f, p, n);      r.src_id = get(f, p, n);
        r.txn_id = get(f, p, 12);    r.rnid = get(f, p, n);        r.flag1 = get(f, p, 1);
        r.rtxn = get(f, p, 12);      r.opcode = chi_req_opcode_e'(get(f, p, 7));
        r.multi_req = get(f, p, 1);  r.sz = get(f, p, 6);          r.addr = get(f, p, c.addr_w);
        r.pas = get(f, p, 3);        r.likely_shared = get(f, p, 1); r.allow_retry = get(f, p, 1);
        r.order = chi_order_e'(get(f, p, 2));
        r.pcrd_type = get(f, p, 4);  r.mem_attr = get(f, p, 4);    r.sattr = get(f, p, 1);
        r.grp = get(f, p, 8);        r.ex = get(f, p, 1);          r.exp_comp_ack = get(f, p, 1);
        r.tag_op = chi_tagop_e'(get(f, p, 2));
        r.trace_tag = get(f, p, 1);  r.mpam = get(f, p, c.mpam_w);
        r.pbha = get(f, p, c.pbha ? 4 : 0);
        r.mec = get(f, p, chi_max(c.mecid_w, c.stream_id_w));
        r.sec_sid1 = get(f, p, c.sec_sid1 ? 1 : 0);
        r.rsvdc = get(f, p, c.req_rsvdc_w);
        return r;
    endfunction

    // ---- RSP (Table B13.7)
    static function wire_t pack_rsp(chi_link_cfg c, chi_rsp_flit_t r);
        wire_t f = '0; int p = 0; int n = c.node_id_w;
        put(f, p, r.qos, 4);       put(f, p, r.tgt_id, n);    put(f, p, r.src_id, n);
        put(f, p, r.txn_id, 12);   put(f, p, r.opcode, 5);    put(f, p, r.resp_err, 2);
        put(f, p, r.resp, 3);      put(f, p, r.fwd, 3);       put(f, p, r.cbusy, 3);
        put(f, p, r.db, 12);       put(f, p, r.pcrd_type, 4); put(f, p, r.tag_op, 2);
        put(f, p, r.trace_tag, 1); put(f, p, r.cache_line_id, 6);
        check_w("RSP", p, chi_rsp_flit_w(c.to_param()));
        return f;
    endfunction

    static function chi_rsp_flit_t unpack_rsp(chi_link_cfg c, wire_t f);
        chi_rsp_flit_t r = '0; int p = 0; int n = c.node_id_w;
        r.qos = get(f, p, 4);      r.tgt_id = get(f, p, n);   r.src_id = get(f, p, n);
        r.txn_id = get(f, p, 12);  r.opcode = chi_rsp_opcode_e'(get(f, p, 5));
        r.resp_err = chi_resperr_e'(get(f, p, 2));
        r.resp = get(f, p, 3);     r.fwd = get(f, p, 3);      r.cbusy = get(f, p, 3);
        r.db = get(f, p, 12);      r.pcrd_type = get(f, p, 4);
        r.tag_op = chi_tagop_e'(get(f, p, 2));
        r.trace_tag = get(f, p, 1); r.cache_line_id = get(f, p, 6);
        return r;
    endfunction

    // ---- SNP (Table B13.8)
    static function wire_t pack_snp(chi_link_cfg c, chi_snp_flit_t s);
        wire_t f = '0; int p = 0; int n = c.node_id_w;
        put(f, p, s.qos, 4);        put(f, p, s.src_id, n);    put(f, p, s.txn_id, 12);
        put(f, p, s.fnid, n);       put(f, p, s.ftxn, 12);     put(f, p, s.opcode, 5);
        put(f, p, s.addr, c.addr_w - 3);                        put(f, p, s.pas, 3);
        put(f, p, s.do_not_go_to_sd, 1); put(f, p, s.ret_to_src, 1); put(f, p, s.trace_tag, 1);
        put(f, p, s.mpam, c.mpam_w); put(f, p, s.mecid, c.mecid_w);
        check_w("SNP", p, chi_snp_flit_w(c.to_param()));
        return f;
    endfunction

    static function chi_snp_flit_t unpack_snp(chi_link_cfg c, wire_t f);
        chi_snp_flit_t s = '0; int p = 0; int n = c.node_id_w;
        s.qos = get(f, p, 4);       s.src_id = get(f, p, n);   s.txn_id = get(f, p, 12);
        s.fnid = get(f, p, n);      s.ftxn = get(f, p, 12);
        s.opcode = chi_snp_opcode_e'(get(f, p, 5));
        s.addr = get(f, p, c.addr_w - 3);                       s.pas = get(f, p, 3);
        s.do_not_go_to_sd = get(f, p, 1); s.ret_to_src = get(f, p, 1); s.trace_tag = get(f, p, 1);
        s.mpam = get(f, p, c.mpam_w); s.mecid = get(f, p, c.mecid_w);
        return s;
    endfunction

    // ---- DAT (Table B13.9)
    static function wire_t pack_dat(chi_link_cfg c, chi_dat_flit_t d);
        wire_t f = '0; int p = 0; int n = c.node_id_w; int dw = c.data_w;
        put(f, p, d.qos, 4);        put(f, p, d.tgt_id, n);    put(f, p, d.src_id, n);
        put(f, p, d.txn_id, 12);    put(f, p, d.hnid, n);      put(f, p, d.opcode, 4);
        put(f, p, d.resp_err, 2);   put(f, p, d.resp, 3);      put(f, p, d.src, 8);
        put(f, p, d.data_pull, 1);  put(f, p, d.cbusy, 3);     put(f, p, d.mecid, c.mecid_w);
        put(f, p, d.dbid, 16);      put(f, p, d.ccid, 2);      put(f, p, d.data_id, 2);
        put(f, p, d.cache_line_id, 6); put(f, p, d.tag_op, 2); put(f, p, d.tag, dw / 32);
        put(f, p, d.tu, dw / 128);  put(f, p, d.trace_tag, 1); put(f, p, d.cah, 1);
        put(f, p, d.num_dat, 2);    put(f, p, d.replicate, 1); put(f, p, d.rsvdc, c.dat_rsvdc_w);
        put(f, p, d.be, dw / 8);    put(f, p, d.data, dw);
        put(f, p, d.data_check, c.data_check ? dw / 8 : 0);
        put(f, p, d.poison, c.poison ? dw / 64 : 0);
        check_w("DAT", p, chi_dat_flit_w(c.to_param()));
        return f;
    endfunction

    static function chi_dat_flit_t unpack_dat(chi_link_cfg c, wire_t f);
        chi_dat_flit_t d = '0; int p = 0; int n = c.node_id_w; int dw = c.data_w;
        d.qos = get(f, p, 4);       d.tgt_id = get(f, p, n);   d.src_id = get(f, p, n);
        d.txn_id = get(f, p, 12);   d.hnid = get(f, p, n);
        d.opcode = chi_dat_opcode_e'(get(f, p, 4));
        d.resp_err = chi_resperr_e'(get(f, p, 2));
        d.resp = get(f, p, 3);      d.src = get(f, p, 8);      d.data_pull = get(f, p, 1);
        d.cbusy = get(f, p, 3);     d.mecid = get(f, p, c.mecid_w);
        d.dbid = get(f, p, 16);     d.ccid = get(f, p, 2);     d.data_id = get(f, p, 2);
        d.cache_line_id = get(f, p, 6); d.tag_op = chi_tagop_e'(get(f, p, 2));
        d.tag = get(f, p, dw / 32); d.tu = get(f, p, dw / 128); d.trace_tag = get(f, p, 1);
        d.cah = get(f, p, 1);       d.num_dat = get(f, p, 2);  d.replicate = get(f, p, 1);
        d.rsvdc = get(f, p, c.dat_rsvdc_w);
        d.be = get(f, p, dw / 8);   d.data = get(f, p, dw);
        d.data_check = get(f, p, c.data_check ? dw / 8 : 0);
        d.poison = get(f, p, c.poison ? dw / 64 : 0);
        return d;
    endfunction
endclass
