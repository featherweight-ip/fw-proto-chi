// Scripted L1 endpoints, one per link side. Each holds its side's
// socket/mirror (`chi`), sends by calling `chi.t.<ch>(f)` and queues every
// inbound flit in a per-channel inbox. One inbox per channel, filled from
// that channel's imp alone, so the endpoint never couples channels.
//
// They are what L1 tests drive, and a starting point for anything that
// wants to script a CHI node at flit level.

// An RN (RN-F/D/I) at L1: holds the RN link's socket.
class chi_l1_rn_ep extends fw_component;
    `FW_CHI_RN_SOCKET_IMP(chi_l1_rn_ep, chi);
    chi_l1_inbox #(chi_rsp_flit_t) rsp_in = new;
    chi_l1_inbox #(chi_dat_flit_t) dat_in = new;
    chi_l1_inbox #(chi_snp_flit_t) snp_in = new;

    function new(string name, fw_component parent); super.new(name, parent); endfunction
    function void build(); chi = new(this); endfunction

    task chi_rsp(input chi_rsp_flit_t f); rsp_in.put(f); endtask
    task chi_dat(input chi_dat_flit_t f); dat_in.put(f); endtask
    task chi_snp(input chi_snp_flit_t f); snp_in.put(f); endtask

    function void clear(); rsp_in.clear(); dat_in.clear(); snp_in.clear(); endfunction
    function bit idle(); return rsp_in.size() == 0 && dat_in.size() == 0 && snp_in.size() == 0; endfunction
endclass

// The interconnect side of an RN link: holds the RN link's mirror.
class chi_l1_icn_rn_ep extends fw_component;
    `FW_CHI_RN_MIRROR_IMP(chi_l1_icn_rn_ep, chi);
    chi_l1_inbox #(chi_req_flit_t) req_in = new;
    chi_l1_inbox #(chi_rsp_flit_t) rsp_in = new;
    chi_l1_inbox #(chi_dat_flit_t) dat_in = new;

    function new(string name, fw_component parent); super.new(name, parent); endfunction
    function void build(); chi = new(this); endfunction

    task chi_req(input chi_req_flit_t f); req_in.put(f); endtask
    task chi_rsp(input chi_rsp_flit_t f); rsp_in.put(f); endtask
    task chi_dat(input chi_dat_flit_t f); dat_in.put(f); endtask

    function void clear(); req_in.clear(); rsp_in.clear(); dat_in.clear(); endfunction
    function bit idle(); return req_in.size() == 0 && rsp_in.size() == 0 && dat_in.size() == 0; endfunction
endclass

// An SN (SN-F/I) at L1: holds the SN link's socket.
class chi_l1_sn_ep extends fw_component;
    `FW_CHI_SN_SOCKET_IMP(chi_l1_sn_ep, chi);
    chi_l1_inbox #(chi_req_flit_t) req_in = new;
    chi_l1_inbox #(chi_dat_flit_t) dat_in = new;

    function new(string name, fw_component parent); super.new(name, parent); endfunction
    function void build(); chi = new(this); endfunction

    task chi_req(input chi_req_flit_t f); req_in.put(f); endtask
    task chi_dat(input chi_dat_flit_t f); dat_in.put(f); endtask

    function void clear(); req_in.clear(); dat_in.clear(); endfunction
    function bit idle(); return req_in.size() == 0 && dat_in.size() == 0; endfunction
endclass

// The interconnect (HN) side of an SN link: holds the SN link's mirror.
class chi_l1_icn_sn_ep extends fw_component;
    `FW_CHI_SN_MIRROR_IMP(chi_l1_icn_sn_ep, chi);
    chi_l1_inbox #(chi_rsp_flit_t) rsp_in = new;
    chi_l1_inbox #(chi_dat_flit_t) dat_in = new;

    function new(string name, fw_component parent); super.new(name, parent); endfunction
    function void build(); chi = new(this); endfunction

    task chi_rsp(input chi_rsp_flit_t f); rsp_in.put(f); endtask
    task chi_dat(input chi_dat_flit_t f); dat_in.put(f); endtask

    function void clear(); rsp_in.clear(); dat_in.clear(); endfunction
    function bit idle(); return rsp_in.size() == 0 && dat_in.size() == 0; endfunction
endclass
