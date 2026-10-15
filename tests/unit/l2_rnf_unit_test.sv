// L2 RN-F suite (design §7.2, l2_rnf; K.07): the RN-F adapter with the
// default snoop handler, against a Home the test scripts at L1. Transactions
// go in through chi_xact_if; the Home's side is played flit by flit, so the
// tests choose exactly when each response and snoop arrives. The flow
// checker watches the link, and the adapter checks every snoop answer
// against the B4.8 snoopee relation. Runs in `tlm` and `xtor`.
//
// The B4.11.1 hazards: a snoop to a line whose read data has partly arrived
// waits until the read is installed; one that arrives before any data is
// answered at once; a CopyBack that a snoop crosses sends its data with the
// state the snoop left (CopyBackWriteData_I).
`include "svunit_defines.svh"

module l2_rnf_unit_test;
    import svunit_pkg::svunit_testcase;
    import chi_types_pkg::*;
    import chi_coh_rules_pkg::*;
    import fw_proto_chi_pkg::*;
    import chi_test_pkg::*;

    string name = "l2_rnf_ut";
    svunit_testcase svunit_ut;
    chi_l2_rnf_env env;

    localparam chi_nodeid_t HOME = 2;
    localparam chi_nodeid_t RN   = 1;

    function void build();
        svunit_ut = new(name);
    endfunction

    task setup();
        svunit_ut.setup();
        chi_env_base::wait_ready();
        $cast(env, chi_env_base::inst);
        env.snp.pref_data = 1;
    endtask

    task teardown();
        #(100ns);
        void'(env.chk.check_quiescent());
        if (env.chk.n_errors != 0) $display("flow checker: %s", env.chk.last_error);
        `FAIL_UNLESS_EQUAL(env.n_errors(), 0)
        env.clear();
        svunit_ut.teardown();
    endtask

    // ---- the RN side --------------------------------------------------------------
    function automatic chi_xact_req_t mk(chi_req_opcode_e op, chi_addr_t a);
        chi_xact_req_t r = chi_xact_req_init();
        r.opcode       = op;
        r.addr         = a;
        r.size         = 3'd6;
        r.mem_attr     = 4'b1101;
        r.snp_attr     = 1'b1;
        r.exp_comp_ack = op inside {CHI_REQ_READ_SHARED, CHI_REQ_READ_CLEAN, CHI_REQ_READ_UNIQUE,
                                    CHI_REQ_CLEAN_UNIQUE, CHI_REQ_MAKE_UNIQUE};
        return r;
    endfunction

    function automatic logic [511:0] rand_line();
        logic [511:0] l;
        for (int i = 0; i < 16; i++) l[32*i +: 32] = $urandom;
        return l;
    endfunction

    // ---- the Home's side ----------------------------------------------------------
    task automatic home_req(output chi_req_flit_t f);
        env.icn_rn.req_in.get(f);
    endtask

    task automatic home_rsp(chi_req_flit_t q, chi_rsp_opcode_e op, logic [2:0] resp = '0,
                            chi_txnid_t dbid = 8'h40);
        chi_rsp_flit_t s = '0;
        s.tgt_id  = q.src_id;
        s.src_id  = HOME;
        s.txn_id  = q.txn_id;
        s.opcode  = op;
        s.resp    = resp;
        s.db.dbid = dbid;
        env.icn_rn.chi.t.rsp(s);
    endtask

    // CompData for request q, packets [first, last] of the line.
    task automatic home_data(chi_req_flit_t q, logic [2:0] resp, logic [511:0] line,
                             int first = 0, int last = 99, chi_txnid_t dbid = 8'h40);
        logic [1:0] ids[$];
        chi_data_ids(ids, q.addr, q.sz.s.size, env.rn_cfg.data_w);
        foreach (ids[i]) if (i >= first && i <= last) begin
            chi_dat_flit_t d = '0;
            d.tgt_id        = q.src_id;
            d.src_id        = HOME;
            d.txn_id        = q.txn_id;
            d.hnid.home_nid = HOME;
            d.dbid          = dbid;
            d.opcode        = CHI_DAT_COMP_DATA;
            d.resp          = resp;
            d.data_id       = ids[i];
            chi_beat_from_line(d, line, '1, env.rn_cfg.data_w);
            d.be            = '0;
            env.icn_rn.chi.t.dat(d);
        end
    endtask

    task automatic home_snp(chi_snp_opcode_e op, chi_addr_t a, bit ret, bit dngsd, chi_txnid_t txn);
        chi_snp_flit_t s = '0;
        s.src_id          = HOME;
        s.txn_id          = txn;
        s.opcode          = op;
        s.addr            = a[CHI_ADDR_W_MAX-1:3];
        s.ret_to_src      = ret;
        s.do_not_go_to_sd = dngsd;
        env.icn_rn.chi.t.snp(s);
    endtask

    // The snoop response to txn: kind, Resp, and the line if it came with data.
    task automatic home_snp_rsp(chi_txnid_t txn, output chi_coh_kind_e k, output logic [2:0] resp,
                                output logic [511:0] line);
        chi_rsp_flit_t r;
        logic [63:0]   m = '0;
        line = '0;
        // (a wait on the inboxes' size() is not re-evaluated by every simulator)
        while (env.icn_rn.rsp_in.size() == 0 && env.icn_rn.dat_in.size() == 0) #(1ns);
        if (env.icn_rn.rsp_in.size() != 0) begin
            env.icn_rn.rsp_in.get(r);
            `FAIL_UNLESS(r.opcode == CHI_RSP_SNP_RESP && r.txn_id == txn)
            k    = CHI_CK_SNP_RESP;
            resp = r.resp;
        end else begin
            logic [1:0] ids[$];
            chi_data_ids(ids, 52'h0, 3'd6, env.rn_cfg.data_w);
            foreach (ids[i]) begin
                chi_dat_flit_t d;
                env.icn_rn.dat_in.get(d);
                `FAIL_UNLESS(d.opcode == CHI_DAT_SNP_RESP_DATA && d.txn_id == txn)
                chi_line_from_beat(line, m, d, env.rn_cfg.data_w, 0);
                resp = d.resp;
            end
            k = CHI_CK_SNP_RESP_DATA;
        end
    endtask

    task automatic home_comp_ack(chi_txnid_t dbid);
        chi_rsp_flit_t r;
        env.icn_rn.rsp_in.get(r);
        `FAIL_UNLESS(r.opcode == CHI_RSP_COMP_ACK && r.txn_id == dbid && r.tgt_id == HOME)
    endtask

    `SVUNIT_TESTS_BEGIN

    // ReadShared, ReadClean, ReadUnique: CompData, then CompAck to HomeNID
    // with TxnID = DBID.
    `SVTEST(coherent_reads)
        chi_req_opcode_e ops[3]  = '{CHI_REQ_READ_SHARED, CHI_REQ_READ_CLEAN, CHI_REQ_READ_UNIQUE};
        logic [2:0]      resp[3] = '{CHI_RESP_UC, CHI_RESP_SC, CHI_RESP_UC};
        foreach (ops[k]) begin
            chi_xact_rsp_t rsp;
            chi_req_flit_t q;
            logic [511:0]  l;
            chi_addr_t     a;
            l = rand_line();
            a = chi_addr_t'(52'h1000 + 64 * k);
            fork
                env.rn.xact.xact(rsp, mk(ops[k], a));
                begin
                    home_req(q);
                    `FAIL_UNLESS(q.opcode == ops[k] && q.exp_comp_ack)
                    home_data(q, resp[k], l);
                    home_comp_ack(8'h40);
                end
            join
            `FAIL_UNLESS(rsp.data === l && rsp.resp == resp[k])
        end
    `SVTEST_END

    // The dataless requests: Comp, and CompAck for CleanUnique and MakeUnique.
    `SVTEST(dataless_requests)
        chi_req_opcode_e ops[6]  = '{CHI_REQ_CLEAN_UNIQUE, CHI_REQ_MAKE_UNIQUE, CHI_REQ_EVICT,
                                     CHI_REQ_CLEAN_SHARED, CHI_REQ_CLEAN_INVALID, CHI_REQ_MAKE_INVALID};
        logic [2:0]      resp[6] = '{CHI_RESP_UC, CHI_RESP_UC, CHI_RESP_I, CHI_RESP_SC, CHI_RESP_I, CHI_RESP_I};
        foreach (ops[k]) begin
            chi_xact_rsp_t rsp;
            chi_req_flit_t q;
            fork
                env.rn.xact.xact(rsp, mk(ops[k], chi_addr_t'(52'h2000 + 64 * k)));
                begin
                    home_req(q);
                    `FAIL_UNLESS(q.opcode == ops[k])
                    home_rsp(q, CHI_RSP_COMP, resp[k], 8'h41);
                    if (q.exp_comp_ack) home_comp_ack(8'h41);
                end
            join
            `FAIL_UNLESS(rsp.resp == resp[k])
        end
    `SVTEST_END

    // The CopyBacks: CompDBIDResp, then CopyBackWriteData with the request's
    // Resp to the DBID; Resp I goes with every byte disabled.
    `SVTEST(copybacks)
        chi_req_opcode_e ops[3]  = '{CHI_REQ_WRITE_BACK_FULL, CHI_REQ_WRITE_CLEAN_FULL, CHI_REQ_WRITE_EVICT_FULL};
        logic [2:0]      resp[3] = '{CHI_RESP_UD_PD, CHI_RESP_UD_PD, CHI_RESP_UC};
        foreach (ops[k]) begin
            chi_xact_rsp_t rsp;
            chi_xact_req_t r;
            chi_req_flit_t q;
            r         = mk(ops[k], chi_addr_t'(52'h3000 + 64 * k));
            r.data    = rand_line();
            r.cb_resp = resp[k];
            fork
                env.rn.xact.xact(rsp, r);
                begin
                    logic [511:0] got;
                    logic [63:0]  m;
                    logic [1:0]   ids[$];
                    got = '0;
                    m   = '0;
                    home_req(q);
                    home_rsp(q, CHI_RSP_COMP_DBID_RESP, '0, 8'h42);
                    chi_data_ids(ids, q.addr, 3'd6, env.rn_cfg.data_w);
                    foreach (ids[i]) begin
                        chi_dat_flit_t d;
                        env.icn_rn.dat_in.get(d);
                        `FAIL_UNLESS(d.opcode == CHI_DAT_COPY_BACK_WRITE_DATA && d.txn_id == 8'h42 && d.resp == resp[k])
                        chi_line_from_beat(got, m, d, env.rn_cfg.data_w, 1);
                    end
                    `FAIL_UNLESS(got === r.data && m == '1)
                end
            join
        end
    `SVTEST_END

    // defer_ack: xact() returns before the CompAck and keeps its TxnID (a
    // second request gets another); comp_ack() sends it and frees the ID.
    `SVTEST(deferred_comp_ack)
        chi_xact_rsp_t rsp, rsp2;
        chi_xact_req_t r = mk(CHI_REQ_READ_SHARED, 52'h4000);
        chi_req_flit_t q, q2;
        r.defer_ack = 1;
        fork
            env.rn.xact.xact(rsp, r);
            begin home_req(q); home_data(q, CHI_RESP_SC, rand_line()); end
        join
        #(100ns);
        `FAIL_UNLESS_EQUAL(env.icn_rn.rsp_in.size(), 0)
        fork
            env.rn.xact.xact(rsp2, mk(CHI_REQ_EVICT, 52'h4040));
            begin home_req(q2); `FAIL_IF(q2.txn_id == q.txn_id) home_rsp(q2, CHI_RSP_COMP, CHI_RESP_I); end
        join
        env.rn.comp_ack(rsp);
        home_comp_ack(8'h40);
    `SVTEST_END

    // defer_cb: xact() returns at CompDBIDResp; cb_data() sends the data.
    `SVTEST(deferred_cb_data)
        chi_xact_rsp_t rsp;
        chi_xact_req_t r = mk(CHI_REQ_WRITE_BACK_FULL, 52'h5000);
        chi_req_flit_t q;
        r.defer_cb = 1;
        r.data     = rand_line();
        fork
            env.rn.xact.xact(rsp, r);
            begin home_req(q); home_rsp(q, CHI_RSP_COMP_DBID_RESP, '0, 8'h43); end
        join
        #(100ns);
        `FAIL_UNLESS_EQUAL(env.icn_rn.dat_in.size(), 0)
        env.rn.cb_data(rsp, r, CHI_RESP_UD_PD);
        begin
            chi_dat_flit_t d;
            env.icn_rn.dat_in.get(d);
            `FAIL_UNLESS(d.txn_id == 8'h43 && d.resp == CHI_RESP_UD_PD)
            env.icn_rn.dat_in.get(d);
        end
    `SVTEST_END

    // Every first-cut snoop in every state the default handler can hold,
    // with each RetToSrc and DoNotGoToSD the snoop permits: the answer is
    // one the B4.8 relation permits (the adapter checks it too), its data is
    // the line's, and the handler's state is the answer's.
    `SVTEST(snoop_every_state)
        chi_snp_opcode_e ops[7] = '{CHI_SNP_ONCE, CHI_SNP_CLEAN, CHI_SNP_SHARED, CHI_SNP_UNIQUE,
                                    CHI_SNP_CLEAN_SHARED, CHI_SNP_CLEAN_INVALID, CHI_SNP_MAKE_INVALID};
        chi_cstate_e     sts[5] = '{CHI_CS_I, CHI_CS_SC, CHI_CS_UC, CHI_CS_UCE, CHI_CS_UD};
        int unsigned     n = 0;
        chi_txnid_t      txn = 1;
        foreach (ops[o]) foreach (sts[s]) for (int f = 0; f < 4; f++) for (int pd = 0; pd < 2; pd++) begin
            bit            ret, dngsd;
            chi_addr_t     a;
            logic [511:0]  l, got;
            chi_coh_kind_e k;
            logic [2:0]    resp;
            ret   = f[0];
            dngsd = f[1];
            a     = chi_addr_t'(52'h8000 + 64 * n);
            l     = rand_line();
            if (!chi_coh_snp_fields_ok(ops[o], ret, dngsd)) continue;
            env.snp.pref_data = pd[0];
            env.snp.set_line(a, sts[s], l);
            home_snp(ops[o], a, ret, dngsd, txn);
            home_snp_rsp(txn, k, resp, got);
            `FAIL_UNLESS(chi_coh_snp_ok(ops[o], sts[s], ret, dngsd, k, resp, env.snp.state(a)))
            if (k == CHI_CK_SNP_RESP_DATA) `FAIL_UNLESS(got === l)
            txn = chi_txnid_t'((txn % 200) + 1);
            n++;
        end
        `FAIL_UNLESS(n > 100)
    `SVTEST_END

    // B4.11.1: a snoop to a line whose read data has partly arrived waits
    // until the read is installed, then answers from the new state.
    `SVTEST(snoop_waits_for_read_data)
        chi_xact_rsp_t rsp;
        chi_req_flit_t q;
        chi_coh_kind_e k;
        logic [2:0]    resp;
        logic [511:0]  l = rand_line(), got;
        chi_addr_t     a = 52'h6000;
        fork
            begin
                env.rn.xact.xact(rsp, mk(CHI_REQ_READ_SHARED, a));
                env.snp.set_line(a, CHI_CS_UC, rsp.data);     // the user installs the read
            end
            begin
                home_req(q);
                home_data(q, CHI_RESP_UC, l, 0, 0);           // the first packet only
                #(100ns);
                home_snp(CHI_SNP_SHARED, a, 1, 1, 8'h11);
                #(200ns);
                `FAIL_UNLESS_EQUAL(env.icn_rn.rsp_in.size(), 0)     // not answered yet
                `FAIL_UNLESS_EQUAL(env.icn_rn.dat_in.size(), 0)
                home_data(q, CHI_RESP_UC, l, 1);              // the rest
                home_comp_ack(8'h40);
            end
        join
        home_snp_rsp(8'h11, k, resp, got);
        `FAIL_UNLESS(k == CHI_CK_SNP_RESP_DATA && resp == CHI_RESP_SC && got === l)
        `FAIL_UNLESS_EQUAL(env.snp.n_waited, 1)
        `FAIL_UNLESS(env.snp.state(a) == CHI_CS_SC)
    `SVTEST_END

    // A snoop before any read data is answered at once, from I.
    `SVTEST(snoop_before_read_data)
        chi_xact_rsp_t rsp;
        chi_req_flit_t q;
        chi_coh_kind_e k;
        logic [2:0]    resp;
        logic [511:0]  got;
        chi_addr_t     a = 52'h6400;
        fork
            env.rn.xact.xact(rsp, mk(CHI_REQ_READ_UNIQUE, a));
            begin
                home_req(q);
                home_snp(CHI_SNP_UNIQUE, a, 0, 1, 8'h12);
                home_snp_rsp(8'h12, k, resp, got);
                `FAIL_UNLESS(k == CHI_CK_SNP_RESP && resp == CHI_RESP_I)
                home_data(q, CHI_RESP_UC, rand_line());
                home_comp_ack(8'h40);
            end
        join
        `FAIL_UNLESS_EQUAL(env.snp.n_waited, 0)
    `SVTEST_END

    // A WriteBackFull crossed by a SnpUnique (B4.11.1): the snoop takes the
    // dirty data (SnpRespData_I_PD); the CopyBack's data then goes as
    // CopyBackWriteData_I, every byte disabled.
    `SVTEST(copyback_crossing_snoop)
        chi_xact_rsp_t rsp;
        chi_xact_req_t r = mk(CHI_REQ_WRITE_BACK_FULL, 52'h7000);
        chi_req_flit_t q;
        chi_coh_kind_e k;
        logic [2:0]    resp;
        logic [511:0]  l = rand_line(), got;
        r.defer_cb = 1;
        r.data     = l;
        env.snp.set_line(r.addr, CHI_CS_UD, l);
        fork
            env.rn.xact.xact(rsp, r);
            begin
                home_req(q);
                home_snp(CHI_SNP_UNIQUE, r.addr, 0, 1, 8'h13);
                home_snp_rsp(8'h13, k, resp, got);
                `FAIL_UNLESS(k == CHI_CK_SNP_RESP_DATA && resp == CHI_RESP_I_PD && got === l)
                home_rsp(q, CHI_RSP_COMP_DBID_RESP, '0, 8'h44);
            end
        join
        `FAIL_UNLESS(env.snp.state(r.addr) == CHI_CS_I)
        env.rn.cb_data(rsp, r, CHI_RESP_I);
        for (int i = 0; i < 2; i++) begin
            chi_dat_flit_t d;
            env.icn_rn.dat_in.get(d);
            `FAIL_UNLESS(d.resp == CHI_RESP_I && d.be == '0)
        end
    `SVTEST_END

    // A coherent request retried: RetryAck, PCrdGrant, the request again
    // with AllowRetry = 0 and the credit.
    `SVTEST(retry_coherent)
        chi_xact_rsp_t rsp;
        chi_req_flit_t q, q2;
        logic [511:0]  l = rand_line();
        fork
            env.rn.xact.xact(rsp, mk(CHI_REQ_READ_UNIQUE, 52'h7400));
            begin
                chi_rsp_flit_t g = '0;
                home_req(q);
                home_rsp(q, CHI_RSP_RETRY_ACK);
                g.tgt_id = RN;  g.src_id = HOME;  g.opcode = CHI_RSP_PCRD_GRANT;
                env.icn_rn.chi.t.rsp(g);
                home_req(q2);
                `FAIL_UNLESS(!q2.allow_retry && q2.opcode == CHI_REQ_READ_UNIQUE)
                home_data(q2, CHI_RESP_UC, l);
                home_comp_ack(8'h40);
            end
        join
        `FAIL_UNLESS(rsp.n_retries == 1 && rsp.data === l)
    `SVTEST_END

    `SVUNIT_TESTS_END
endmodule
