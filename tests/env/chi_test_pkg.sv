// Test environments (design §7.1). Tests use ONLY the API handles an env
// holds; which implementation sits behind them is the VIEW, chosen by which
// harness file (tests/env/<view>/chi_l<N>_harness.sv) is compiled in.
package chi_test_pkg;
    import fw_hdl_pkg::*;
    import chi_types_pkg::*;
    import fw_proto_chi_pkg::*;

    // The link properties every test link uses (both views): the defaults,
    // plus Data_Poison so poison is carried end to end.
    localparam chi_link_param_t CHI_TEST_PARAM = '{
        node_id_w: 7, addr_w: 48, data_w: 256,
        req_rsvdc_w: 0, dat_rsvdc_w: 0, mpam_w: 0, mecid_w: 0, stream_id_w: 0,
        pbha: 1'b0, sec_sid1: 1'b0, data_check: 1'b0, poison: 1'b1};

    // What every env has: the two link configurations, link control for each
    // of the four link ends, a recorder of every flit seen on either link
    // (link names "rn" and "sn"), and the ready handshake with the tests.
    //
    // A system of two links:  RN-side <-- RN link --> ICN/Home <-- SN link --> SN-side
    class chi_env_base extends fw_component implements fw_runnable;
        static chi_env_base inst;

        chi_link_cfg     rn_cfg;
        chi_link_cfg     sn_cfg;
        fw_port #(chi_link_ctrl_if) rn_ctrl, icn_rn_ctrl, sn_ctrl, icn_sn_ctrl;
        // Publishers (TLM taps or pin monitors) bind to fan.in; the fanout
        // feeds the recorder and whatever else an env subscribes.
        chi_mon_fanout   fan;
        chi_mon_recorder mon;
        bit              ready;

        function new(string name, fw_component parent);
            super.new(name, parent);
            rn_cfg = chi_link_cfg::from_param(CHI_TEST_PARAM);
            sn_cfg = chi_link_cfg::from_param(CHI_TEST_PARAM);
            inst   = this;
            add_runnable(this);
        endfunction

        function void build();
            rn_ctrl     = new("rn_ctrl", this);
            icn_rn_ctrl = new("icn_rn_ctrl", this);
            sn_ctrl     = new("sn_ctrl", this);
            icn_sn_ctrl = new("icn_sn_ctrl", this);
            mon         = new("mon", this);
            fan         = new("fan", this);
        endfunction

        function void connect();
            fan.subscribe(mon);
        endfunction

        // Every end asked up (or not).
        function void set_all_up(bit up);
            rn_ctrl.t.set_up(up); icn_rn_ctrl.t.set_up(up);
            sn_ctrl.t.set_up(up); icn_sn_ctrl.t.set_up(up);
        endfunction

        // A view whose links need bring-up (pins) overrides this.
        virtual task link_up();
        endtask

        task run();
            link_up();
            ready = 1;
        endtask

        // Wait for the env to be built and its links up.
        static task wait_ready();
            while (inst == null || !inst.ready) #1;
        endtask

        virtual function bit idle();
            return 1;
        endfunction

        virtual function void clear();
            mon.clear();
        endfunction
    endclass

    // L1: scripted flit endpoints on both sides of both links.
    //   rn  (socket) <-- RN link -->  icn_rn (mirror)
    //   sn  (socket) <-- SN link -->  icn_sn (mirror)
    class chi_l1_env extends chi_env_base;
        chi_l1_rn_ep     rn;
        chi_l1_icn_rn_ep icn_rn;
        chi_l1_sn_ep     sn;
        chi_l1_icn_sn_ep icn_sn;

        function new(string name, fw_component parent); super.new(name, parent); endfunction

        function void build();
            super.build();
            rn     = new("rn", this);
            icn_rn = new("icn_rn", this);
            sn     = new("sn", this);
            icn_sn = new("icn_sn", this);
        endfunction

        virtual function bit idle();
            return rn.idle() && icn_rn.idle() && sn.idle() && icn_sn.idle();
        endfunction

        virtual function void clear();
            super.clear();
            rn.clear(); icn_rn.clear(); sn.clear(); icn_sn.clear();
        endfunction
    endclass

    // L2: an RN-I adapter, the test Home (interconnect), an SN adapter and
    // the memory behind it. Tests call `rn.xact.xact()`.
    //   rn.chi (socket) <-- RN link --> home.rn (mirror)
    //   home.sn (mirror) <-- SN link --> sn.chi (socket);  sn.mem -> mem
    class chi_l2_env extends chi_env_base;
        chi_rn_adapter rn;
        chi_test_home  home;
        chi_sn_adapter sn;
        chi_mem_model  mem;
        chi_flow_check chk;      // every flit on both links, checked
        // L3: fw_mem_if over the RN adapter, 64-bit accesses.
        chi_to_mem #(logic [51:0], logic [63:0], logic [7:0]) to_mem;

        function new(string name, fw_component parent); super.new(name, parent); endfunction

        function void build();
            super.build();
            rn   = new("rn", this, rn_cfg);
            home = new("home", this, rn_cfg);
            sn   = new("sn", this, sn_cfg);
            mem  = new("mem", this);
            chk  = new("chk", this, rn_cfg);
            to_mem = new("to_mem", this);
        endfunction

        function void connect();
            super.connect();
            sn.mem.connect(mem.in);
            fan.subscribe(chk);
            to_mem.xact.connect(rn.xact);
        endfunction

        function int unsigned n_errors();
            return rn.n_errors + home.n_errors + sn.n_errors + chk.n_errors;
        endfunction

        virtual function void clear();
            super.clear();
            chk.reset();
        endfunction

        virtual function bit idle();
            return n_errors() == 0;
        endfunction
    endclass

    // L2 RN-F (K.07, l2_rnf): the RN-F adapter with the default snoop
    // handler, against a Home the test scripts at L1 (the ICN end of the RN
    // link). Tests call rn.xact.xact(), keep the handler's line store, and
    // play the Home through icn_rn. The SN link is idle.
    //   rn.chi (socket) <-- RN link --> icn_rn.chi (mirror);  rn.snp -> snp
    //   sn.chi (socket) <-- SN link --> icn_sn.chi (mirror)
    class chi_l2_rnf_env extends chi_env_base;
        chi_rnf_adapter  rn;
        chi_snp_default  snp;
        chi_l1_icn_rn_ep icn_rn;
        chi_l1_sn_ep     sn;
        chi_l1_icn_sn_ep icn_sn;
        chi_flow_check   chk;      // every flit on both links, checked

        function new(string name, fw_component parent); super.new(name, parent); endfunction

        function void build();
            super.build();
            rn     = new("rn", this, rn_cfg);
            snp    = new("snp", this);
            icn_rn = new("icn_rn", this);
            sn     = new("sn", this);
            icn_sn = new("icn_sn", this);
            chk    = new("chk", this, rn_cfg);
        endfunction

        function void connect();
            super.connect();
            rn.snp.connect(snp.xp);
            fan.subscribe(chk);
        endfunction

        function int unsigned n_errors();
            return rn.n_errors + chk.n_errors + chk.n_unchecked;
        endfunction

        virtual function void clear();
            super.clear();
            chk.reset();
            icn_rn.clear();
            snp.clear();
        endfunction

        virtual function bit idle();
            return n_errors() == 0;
        endfunction
    endclass

    // ------------------------------------------------------------------
    // Reset on request. The harness pulses its reset; fw_root tears the class
    // tree down and builds a fresh one. Returns once the new env is ready.
    // ------------------------------------------------------------------
    bit reset_req;

    // Set by a harness whose transfers take simulated time (pins). In the
    // `tlm` view every transfer completes in zero time.
    bit view_timed;

    task automatic request_reset();
        reset_req = 1'b1;
        wait (!reset_req);
        chi_env_base::wait_ready();
    endtask

    // ------------------------------------------------------------------
    // Flit generators. Every flit is random, has a non-zero (protocol)
    // opcode, and is pre-masked to the link configuration, so the
    // expectation "received == sent" holds in every view (chi_link_cfg).
    // ------------------------------------------------------------------
    chi_req_opcode_e req_ops[$];
    chi_rsp_opcode_e rsp_ops[$];
    chi_snp_opcode_e snp_ops[$];
    chi_dat_opcode_e dat_ops[$];

    function automatic void init_ops();
        chi_req_opcode_e q; chi_rsp_opcode_e r; chi_snp_opcode_e s; chi_dat_opcode_e d;
        if (req_ops.size() != 0) return;
        q = q.first(); do begin if (q != CHI_REQ_LCRD_RETURN) req_ops.push_back(q); q = q.next(); end while (q != q.first());
        r = r.first(); do begin if (r != CHI_RSP_LCRD_RETURN) rsp_ops.push_back(r); r = r.next(); end while (r != r.first());
        s = s.first(); do begin if (s != CHI_SNP_LCRD_RETURN) snp_ops.push_back(s); s = s.next(); end while (s != s.first());
        d = d.first(); do begin if (d != CHI_DAT_LCRD_RETURN) dat_ops.push_back(d); d = d.next(); end while (d != d.first());
    endfunction

    function automatic logic [1023:0] rand_bits();
        logic [1023:0] v;
        for (int i = 0; i < 32; i++) v[i*32 +: 32] = $urandom;
        return v;
    endfunction

    function automatic chi_req_flit_t rand_req(chi_link_cfg cfg);
        chi_req_flit_t f = chi_req_flit_t'(rand_bits());
        init_ops();
        f.opcode = req_ops[$urandom_range(req_ops.size()-1)];
        return cfg.mask_req(f);
    endfunction

    function automatic chi_rsp_flit_t rand_rsp(chi_link_cfg cfg);
        chi_rsp_flit_t f = chi_rsp_flit_t'(rand_bits());
        init_ops();
        f.opcode = rsp_ops[$urandom_range(rsp_ops.size()-1)];
        return cfg.mask_rsp(f);
    endfunction

    function automatic chi_snp_flit_t rand_snp(chi_link_cfg cfg);
        chi_snp_flit_t f = chi_snp_flit_t'(rand_bits());
        init_ops();
        f.opcode = snp_ops[$urandom_range(snp_ops.size()-1)];
        return cfg.mask_snp(f);
    endfunction

    function automatic chi_dat_flit_t rand_dat(chi_link_cfg cfg);
        chi_dat_flit_t f = chi_dat_flit_t'(rand_bits());
        init_ops();
        f.opcode = dat_ops[$urandom_range(dat_ops.size()-1)];
        return cfg.mask_dat(f);
    endfunction
endpackage
