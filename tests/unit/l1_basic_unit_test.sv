// L1 suite (design §7.2, l1_basic): the L1 contract, checked through the API
// handles only. The same file runs in every view.
`include "svunit_defines.svh"

module l1_basic_unit_test;
    import svunit_pkg::svunit_testcase;
    import chi_types_pkg::*;
    import fw_proto_chi_pkg::*;
    import chi_test_pkg::*;

    string name = "l1_basic_ut";
    svunit_testcase svunit_ut;
    chi_l1_env env;

    localparam int N = 16;

    function void build();
        svunit_ut = new(name);
    endfunction

    task setup();
        svunit_ut.setup();
        chi_env_base::wait_ready();
        $cast(env, chi_env_base::inst);
    endtask

    // Every test leaves the links quiescent: nothing undelivered, no stall.
    task teardown();
        `FAIL_UNLESS(env.idle())
        env.clear();
        svunit_ut.teardown();
    endtask

    // Bounded wait for the time-consuming views; zero-time in `tlm`.
    // The harnesses' clock period is 10 ps (time unit 1 ps): 20 ns is 2000 cycles.
    localparam time TMO = 20ns;

    // ---- one channel, one direction: send n, expect the same n in order
    `define CHI_XFER(CH, SEND, INBOX, CFG, GEN, NUM) \
        begin \
            chi_``CH``_flit_t sent[$], got; \
            int bad = 0; \
            for (int i = 0; i < NUM; i++) sent.push_back(GEN(CFG)); \
            fork \
                foreach (sent[i]) SEND.CH(sent[i]); \
                foreach (sent[i]) begin \
                    INBOX.get(got); \
                    if (got !== sent[i]) bad++; \
                end \
            join \
            `FAIL_UNLESS_EQUAL(bad, 0) \
        end

    `SVUNIT_TESTS_BEGIN

    // RN -> ICN: REQ, RSP, DAT each arrive in order, unchanged.
    `SVTEST(rn_tx_channels)
        `CHI_XFER(req, env.rn.chi.t, env.icn_rn.req_in, env.rn_cfg, rand_req, N)
        `CHI_XFER(rsp, env.rn.chi.t, env.icn_rn.rsp_in, env.rn_cfg, rand_rsp, N)
        `CHI_XFER(dat, env.rn.chi.t, env.icn_rn.dat_in, env.rn_cfg, rand_dat, N)
    `SVTEST_END

    // ICN -> RN: RSP, DAT, SNP.
    `SVTEST(rn_rx_channels)
        `CHI_XFER(rsp, env.icn_rn.chi.t, env.rn.rsp_in, env.rn_cfg, rand_rsp, N)
        `CHI_XFER(dat, env.icn_rn.chi.t, env.rn.dat_in, env.rn_cfg, rand_dat, N)
        `CHI_XFER(snp, env.icn_rn.chi.t, env.rn.snp_in, env.rn_cfg, rand_snp, N)
    `SVTEST_END

    // SN link, both directions: ICN -> SN REQ/DAT, SN -> ICN RSP/DAT.
    `SVTEST(sn_link_channels)
        `CHI_XFER(req, env.icn_sn.chi.t, env.sn.req_in,     env.sn_cfg, rand_req, N)
        `CHI_XFER(dat, env.icn_sn.chi.t, env.sn.dat_in,     env.sn_cfg, rand_dat, N)
        `CHI_XFER(rsp, env.sn.chi.t,     env.icn_sn.rsp_in, env.sn_cfg, rand_rsp, N)
        `CHI_XFER(dat, env.sn.chi.t,     env.icn_sn.dat_in, env.sn_cfg, rand_dat, N)
    `SVTEST_END

    // All ten channel-directions at once; each keeps its own order.
    `SVTEST(all_channels_concurrent)
        fork
            `CHI_XFER(req, env.rn.chi.t,     env.icn_rn.req_in, env.rn_cfg, rand_req, 4*N)
            `CHI_XFER(rsp, env.rn.chi.t,     env.icn_rn.rsp_in, env.rn_cfg, rand_rsp, 4*N)
            `CHI_XFER(dat, env.rn.chi.t,     env.icn_rn.dat_in, env.rn_cfg, rand_dat, 4*N)
            `CHI_XFER(rsp, env.icn_rn.chi.t, env.rn.rsp_in,     env.rn_cfg, rand_rsp, 4*N)
            `CHI_XFER(dat, env.icn_rn.chi.t, env.rn.dat_in,     env.rn_cfg, rand_dat, 4*N)
            `CHI_XFER(snp, env.icn_rn.chi.t, env.rn.snp_in,     env.rn_cfg, rand_snp, 4*N)
            `CHI_XFER(req, env.icn_sn.chi.t, env.sn.req_in,     env.sn_cfg, rand_req, 4*N)
            `CHI_XFER(dat, env.icn_sn.chi.t, env.sn.dat_in,     env.sn_cfg, rand_dat, 4*N)
            `CHI_XFER(rsp, env.sn.chi.t,     env.icn_sn.rsp_in, env.sn_cfg, rand_rsp, 4*N)
            `CHI_XFER(dat, env.sn.chi.t,     env.icn_sn.dat_in, env.sn_cfg, rand_dat, 4*N)
        join
    `SVTEST_END

    // Channel independence (B13.4.1): with the ICN refusing REQ
    // indefinitely, every other channel of the RN link still flows in both
    // directions. Then REQ is released and delivers everything, in order.
    `SVTEST(req_stalled_others_flow)
        chi_req_flit_t reqs[$], rq;
        bit others_done = 0;
        for (int i = 0; i < N; i++) reqs.push_back(rand_req(env.rn_cfg));
        env.icn_rn.req_in.stall = 1;
        fork
            foreach (reqs[i]) env.rn.chi.t.req(reqs[i]);
            begin
                fork
                    `CHI_XFER(rsp, env.rn.chi.t,     env.icn_rn.rsp_in, env.rn_cfg, rand_rsp, N)
                    `CHI_XFER(dat, env.rn.chi.t,     env.icn_rn.dat_in, env.rn_cfg, rand_dat, N)
                    `CHI_XFER(rsp, env.icn_rn.chi.t, env.rn.rsp_in,     env.rn_cfg, rand_rsp, N)
                    `CHI_XFER(dat, env.icn_rn.chi.t, env.rn.dat_in,     env.rn_cfg, rand_dat, N)
                    `CHI_XFER(snp, env.icn_rn.chi.t, env.rn.snp_in,     env.rn_cfg, rand_snp, N)
                join
                others_done = 1;
                `FAIL_UNLESS_EQUAL(env.icn_rn.req_in.n_recv, 0)
                env.icn_rn.req_in.stall = 0;
            end
            begin
                #(TMO);
                `FAIL_IF_LOG(!others_done, "other channels blocked behind a stalled REQ")
                env.icn_rn.req_in.stall = 0;
            end
        join_any
        foreach (reqs[i]) begin
            env.icn_rn.req_in.get(rq);
            `FAIL_UNLESS(rq === reqs[i])
        end
        `FAIL_UNLESS(others_done)
        disable fork;
    `SVTEST_END

    // Every protocol opcode of every channel crosses the link intact.
    `SVTEST(every_opcode)
        chi_req_flit_t q, gq; chi_rsp_flit_t r, gr; chi_snp_flit_t s, gs; chi_dat_flit_t d, gd;
        init_ops();
        foreach (req_ops[i]) begin
            q = rand_req(env.rn_cfg); q.opcode = req_ops[i];
            env.rn.chi.t.req(q); env.icn_rn.req_in.get(gq);
            `FAIL_UNLESS(gq === q)
        end
        foreach (rsp_ops[i]) begin
            r = rand_rsp(env.rn_cfg); r.opcode = rsp_ops[i];
            env.icn_rn.chi.t.rsp(r); env.rn.rsp_in.get(gr);
            `FAIL_UNLESS(gr === r)
        end
        foreach (snp_ops[i]) begin
            s = rand_snp(env.rn_cfg); s.opcode = snp_ops[i];
            env.icn_rn.chi.t.snp(s); env.rn.snp_in.get(gs);
            `FAIL_UNLESS(gs === s)
        end
        foreach (dat_ops[i]) begin
            d = rand_dat(env.rn_cfg); d.opcode = dat_ops[i];
            env.rn.chi.t.dat(d); env.icn_rn.dat_in.get(gd);
            `FAIL_UNLESS(gd === d)
        end
    `SVTEST_END

    // The monitor path (design §5.3) sees every protocol flit on both links,
    // per link, direction and channel, in order and unchanged -- from the TLM
    // taps in `tlm`, from the pin monitors in `xtor`.
    `SVTEST(monitor_sees_every_flit)
        chi_req_flit_t q[$], gq;
        chi_snp_flit_t p[$], gp;
        chi_dat_flit_t d[$], gd;
        chi_msg got[$];
        int bad = 0;
        env.mon.clear();
        for (int i = 0; i < N; i++) begin
            q.push_back(rand_req(env.rn_cfg));
            p.push_back(rand_snp(env.rn_cfg));
            d.push_back(rand_dat(env.sn_cfg));
        end
        fork
            foreach (q[i]) env.rn.chi.t.req(q[i]);
            foreach (q[i]) env.icn_rn.req_in.get(gq);
            foreach (p[i]) env.icn_rn.chi.t.snp(p[i]);
            foreach (p[i]) env.rn.snp_in.get(gp);
            foreach (d[i]) env.sn.chi.t.dat(d[i]);
            foreach (d[i]) env.icn_sn.dat_in.get(gd);
        join
        #(1ns);   // let the pin monitors' last observations through
        // Nothing else was published: no link flits, no other channels.
        `FAIL_UNLESS_EQUAL(env.mon.msgs.size(), 3*N)
        env.mon.select(got, "rn", CHI_DIR_UP, CHI_CH_REQ);
        `FAIL_UNLESS_EQUAL(got.size(), N)
        foreach (got[i]) if (got[i].req !== q[i]) bad++;
        env.mon.select(got, "rn", CHI_DIR_DOWN, CHI_CH_SNP);
        `FAIL_UNLESS_EQUAL(got.size(), N)
        foreach (got[i]) if (got[i].snp !== p[i]) bad++;
        env.mon.select(got, "sn", CHI_DIR_UP, CHI_CH_DAT);
        `FAIL_UNLESS_EQUAL(got.size(), N)
        foreach (got[i]) if (got[i].dat !== d[i]) bad++;
        `FAIL_UNLESS_EQUAL(bad, 0)
    `SVTEST_END

    // Back-to-back full-payload DAT.
    `SVTEST(dat_max_rate)
        `CHI_XFER(dat, env.rn.chi.t, env.icn_rn.dat_in, env.rn_cfg, rand_dat, 8*N)
    `SVTEST_END

    `SVUNIT_TESTS_END
endmodule
