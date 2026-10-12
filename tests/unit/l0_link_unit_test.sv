// Link suite (design §7.2, l0_link): activation and deactivation with traffic
// around them, driven only through the link-control and L1 API handles.
// Meaningful in the `xtor` view, where a real L0 sits behind the handles
// (and the pin checkers watch every cycle); in `tlm` the same steps run
// against the trivial always-available link.
`include "svunit_defines.svh"

module l0_link_unit_test;
    import svunit_pkg::svunit_testcase;
    import chi_types_pkg::*;
    import fw_proto_chi_pkg::*;
    import chi_test_pkg::*;

    string name = "l0_link_ut";
    svunit_testcase svunit_ut;
    chi_l1_env env;

    localparam int N = 8;
    // The harnesses' clock period is 10 ps (time unit 1 ps): 20 ns is 2000 cycles.
    localparam time TMO = 20ns;

    function void build();
        svunit_ut = new(name);
    endfunction

    task setup();
        svunit_ut.setup();
        chi_env_base::wait_ready();
        $cast(env, chi_env_base::inst);
        env.set_all_up(1);
    endtask

    task teardown();
        env.set_all_up(1);
        `FAIL_UNLESS(env.idle())
        env.clear();
        svunit_ut.teardown();
    endtask

    // Bounded wait: fails the test instead of hanging the run.
    `define WITHIN(T, STMT, WHAT) \
        begin \
            bit done_ = 0; \
            fork \
                begin STMT; done_ = 1; end \
                #(T); \
            join_any \
            disable fork; \
            `FAIL_UNLESS_LOG(done_, WHAT) \
        end

    // Send n REQ flits RN -> ICN and check they arrive in order.
    task automatic req_stream(int n);
        chi_req_flit_t sent[$], got;
        int bad = 0;
        for (int i = 0; i < n; i++) sent.push_back(rand_req(env.rn_cfg));
        fork
            foreach (sent[i]) env.rn.chi.t.req(sent[i]);
            foreach (sent[i]) begin
                env.icn_rn.req_in.get(got);
                if (got !== sent[i]) bad++;
            end
        join
        `FAIL_UNLESS_EQUAL(bad, 0)
    endtask

    // ICN -> RN SNP stream.
    task automatic snp_stream(int n);
        chi_snp_flit_t sent[$], got;
        int bad = 0;
        for (int i = 0; i < n; i++) sent.push_back(rand_snp(env.rn_cfg));
        fork
            foreach (sent[i]) env.icn_rn.chi.t.snp(sent[i]);
            foreach (sent[i]) begin
                env.rn.snp_in.get(got);
                if (got !== sent[i]) bad++;
            end
        join
        `FAIL_UNLESS_EQUAL(bad, 0)
    endtask

    `SVUNIT_TESTS_BEGIN

    // Reset exit: every link comes up on its own.
    `SVTEST(links_come_up)
        `WITHIN(TMO, env.rn_ctrl.t.wait_run(), "RN link did not reach RUN")
        `WITHIN(TMO, env.icn_rn_ctrl.t.wait_run(), "RN link (ICN end) did not reach RUN")
        `WITHIN(TMO, env.sn_ctrl.t.wait_run(), "SN link did not reach RUN")
        `WITHIN(TMO, env.icn_sn_ctrl.t.wait_run(), "SN link (HN end) did not reach RUN")
    `SVTEST_END

    // Both ends let go: the link deactivates fully (every credit returned,
    // which the pin checkers verify), then traffic brings it back.
    `SVTEST(deactivate_then_traffic_reactivates)
        req_stream(N);
        env.set_all_up(0);
        `WITHIN(TMO, env.rn_ctrl.t.wait_stop(), "RN link did not reach STOP")
        `WITHIN(TMO, env.icn_rn_ctrl.t.wait_stop(), "RN link (ICN end) did not reach STOP")
        `WITHIN(TMO, req_stream(N), "traffic did not re-activate the link")
        `WITHIN(TMO, snp_stream(N), "reverse traffic did not flow")
    `SVTEST_END

    // Repeated down/up cycles, each with traffic in both directions.
    `SVTEST(deactivate_reactivate_cycles)
        for (int i = 0; i < 4; i++) begin
            env.set_all_up(0);
            `WITHIN(TMO, env.rn_ctrl.t.wait_stop(), "link did not reach STOP")
            env.set_all_up(1);
            `WITHIN(TMO, env.rn_ctrl.t.wait_run(), "link did not reach RUN")
            fork
                req_stream(N);
                snp_stream(N);
            join
        end
    `SVTEST_END

    // The interconnect end deactivates while the RN is mid-stream: the RN's
    // TX must follow (B14.6.1), its queued flits wait, then re-activate the
    // link and arrive in order. Run both ways round.
    `SVTEST(remote_deactivation_mid_traffic)
        env.icn_rn_ctrl.t.set_up(0);
        env.rn_ctrl.t.set_up(0);
        `WITHIN(TMO, fork req_stream(4*N); snp_stream(4*N); join, "streams stalled across deactivation")
        env.icn_rn_ctrl.t.set_up(1);
        env.rn_ctrl.t.set_up(1);
        `WITHIN(TMO, env.rn_ctrl.t.wait_run(), "link did not return to RUN")
    `SVTEST_END

    // Credit starvation: with the ICN refusing REQ, the RN's REQ credits
    // run out and the link stays up; release brings every flit through.
    `SVTEST(credit_starvation_recovery)
        chi_req_flit_t sent[$], got;
        for (int i = 0; i < 4*N; i++) sent.push_back(rand_req(env.rn_cfg));
        env.icn_rn.req_in.stall = 1;
        fork
            foreach (sent[i]) env.rn.chi.t.req(sent[i]);
            begin
                #(TMO / 10);
                `FAIL_UNLESS(env.icn_rn.req_in.n_recv <= 1)
                env.icn_rn.req_in.stall = 0;
            end
        join
        foreach (sent[i]) begin
            env.icn_rn.req_in.get(got);
            `FAIL_UNLESS(got === sent[i])
        end
    `SVTEST_END

    // Reset in mid-traffic, in both directions at once: the class tree is torn
    // down (fw_root restart), the link cores and transactors reset, and the
    // fresh env brings the links back up and carries traffic. The pin
    // checkers watch the whole sequence.
    `SVTEST(reset_mid_traffic)
        fork
            begin
                fork
                    req_stream(8*N);
                    snp_stream(8*N);
                join_none
                #(300ps);    // 30 cycles: some flits delivered, most not
                disable fork;
            end
        join
        // With pins, the reset must land mid-stream: some flits through, not all.
        `FAIL_UNLESS(env.icn_rn.req_in.n_recv > 0)
        if (view_timed) `FAIL_UNLESS(env.icn_rn.req_in.n_recv < 8*N)
        request_reset();
        $cast(env, chi_env_base::inst);
        `FAIL_UNLESS(env.idle())
        `WITHIN(TMO, env.rn_ctrl.t.wait_run(), "RN link did not come back after reset")
        `WITHIN(TMO, fork req_stream(N); snp_stream(N); join, "no traffic after reset")
    `SVTEST_END

    `SVUNIT_TESTS_END
endmodule
