// Static properties of one CHI link (design §3.5, §4): the B16 interface
// properties that set the wire layout. Both ends of a link must agree.
//
// The class layer carries max-width flits (chi_types_pkg); a link narrower
// than the maximum delivers each flit MASKED to its configuration. The mask_*
// functions are that projection, and they define the L1 contract precisely:
// what arrives is mask(what was sent). A direct TLM bind does not mask, so a
// test that wants one expectation for every view sends pre-masked flits.
class chi_link_cfg;
    int unsigned node_id_w   = 7;     // NodeID_Width, 7..16
    int unsigned addr_w      = 48;    // Req_Addr_Width, 44..52
    int unsigned data_w      = 256;   // Data_Width, 128/256/512
    int unsigned req_rsvdc_w = 0;     // Req_RSVDC_Width
    int unsigned dat_rsvdc_w = 0;     // Dat_RSVDC_Width
    int unsigned mpam_w      = 0;     // 0, 12 (MPAM_Support), 15 (with MPAM_SP)
    int unsigned mecid_w     = 0;     // 0 or 16 (MEC_Support)
    int unsigned stream_id_w = 0;     // 0 or 16 (DevAssign_Support)
    bit          pbha        = 0;     // PBHA_Support
    bit          sec_sid1    = 0;     // DevAssign_Support
    bit          data_check  = 0;     // Data_Check
    bit          poison      = 0;     // Data_Poison

    function new(int unsigned node_id_w = 7, int unsigned addr_w = 48,
                 int unsigned data_w = 256);
        this.node_id_w = node_id_w;
        this.addr_w    = addr_w;
        this.data_w    = data_w;
    endfunction

    // The same properties as the parameter struct the cores and wrappers use.
    static function chi_link_cfg from_param(chi_link_param_t p);
        chi_link_cfg c = new(p.node_id_w, p.addr_w, p.data_w);
        c.req_rsvdc_w = p.req_rsvdc_w;
        c.dat_rsvdc_w = p.dat_rsvdc_w;
        c.mpam_w      = p.mpam_w;
        c.mecid_w     = p.mecid_w;
        c.stream_id_w = p.stream_id_w;
        c.pbha        = p.pbha;
        c.sec_sid1    = p.sec_sid1;
        c.data_check  = p.data_check;
        c.poison      = p.poison;
        return c;
    endfunction

    function chi_link_param_t to_param();
        chi_link_param_t p;
        p.node_id_w   = node_id_w;
        p.addr_w      = addr_w;
        p.data_w      = data_w;
        p.req_rsvdc_w = req_rsvdc_w;
        p.dat_rsvdc_w = dat_rsvdc_w;
        p.mpam_w      = mpam_w;
        p.mecid_w     = mecid_w;
        p.stream_id_w = stream_id_w;
        p.pbha        = pbha;
        p.sec_sid1    = sec_sid1;
        p.data_check  = data_check;
        p.poison      = poison;
        return p;
    endfunction

    // Empty when compatible; else names the first mismatching property.
    function string compatible(chi_link_cfg o);
        if (o == null) return "peer has no chi_link_cfg";
        if (node_id_w   != o.node_id_w)   return "NodeID_Width";
        if (addr_w      != o.addr_w)      return "Req_Addr_Width";
        if (data_w      != o.data_w)      return "Data_Width";
        if (req_rsvdc_w != o.req_rsvdc_w) return "Req_RSVDC_Width";
        if (dat_rsvdc_w != o.dat_rsvdc_w) return "Dat_RSVDC_Width";
        if (mpam_w      != o.mpam_w)      return "MPAM width";
        if (mecid_w     != o.mecid_w)     return "MECID_Width";
        if (stream_id_w != o.stream_id_w) return "StreamID width";
        if (pbha        != o.pbha)        return "PBHA_Support";
        if (sec_sid1    != o.sec_sid1)    return "SecSID1";
        if (data_check  != o.data_check)  return "Data_Check";
        if (poison      != o.poison)      return "Data_Poison";
        return "";
    endfunction

    // Low-w-bit mask, w = 0..512.
    static function logic [CHI_DATA_W_MAX-1:0] lo(int unsigned w);
        return (w == 0) ? '0 : ({CHI_DATA_W_MAX{1'b1}} >> (CHI_DATA_W_MAX - w));
    endfunction

    function chi_req_flit_t mask_req(chi_req_flit_t f);
        int unsigned me = (mecid_w > stream_id_w) ? mecid_w : stream_id_w;
        f.tgt_id        &= lo(node_id_w);
        f.src_id        &= lo(node_id_w);
        f.rnid          &= lo(node_id_w);
        f.addr          &= lo(addr_w);
        f.mpam          &= lo(mpam_w);
        f.pbha          &= pbha ? 4'hF : 4'h0;
        f.mec           &= lo(me);
        f.sec_sid1      &= sec_sid1;
        f.rsvdc         &= lo(req_rsvdc_w);
        return f;
    endfunction

    function chi_rsp_flit_t mask_rsp(chi_rsp_flit_t f);
        f.tgt_id &= lo(node_id_w);
        f.src_id &= lo(node_id_w);
        return f;
    endfunction

    function chi_snp_flit_t mask_snp(chi_snp_flit_t f);
        f.src_id &= lo(node_id_w);
        f.fnid   &= lo(node_id_w);
        f.addr   &= lo(addr_w - 3);
        f.mpam   &= lo(mpam_w);
        f.mecid  &= lo(mecid_w);
        return f;
    endfunction

    function chi_dat_flit_t mask_dat(chi_dat_flit_t f);
        f.tgt_id     &= lo(node_id_w);
        f.src_id     &= lo(node_id_w);
        f.hnid       &= lo(node_id_w);
        f.mecid      &= lo(mecid_w);
        f.rsvdc      &= lo(dat_rsvdc_w);
        f.tag        &= lo(data_w / 32);
        f.tu         &= lo(data_w / 128);
        f.be         &= lo(data_w / 8);
        f.data       &= lo(data_w);
        f.data_check &= data_check ? lo(data_w / 8) : '0;
        f.poison     &= poison ? lo(data_w / 64) : '0;
        return f;
    endfunction
endclass
