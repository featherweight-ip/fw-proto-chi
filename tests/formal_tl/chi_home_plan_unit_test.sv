// Transaction-level proofs of the test Home's choices (design §9 F4).
//
// chi_test_home takes what it does with a request, and every field value it
// decides, from chi_home_plan_pkg. These tests compose that plan with the
// flow automaton on both of the Home's links, for one request:
//
//   requester --request--> Home --request--> Subordinate
//
// The request, the policy's draw, the Home's injected error and everything
// the Subordinate answers are free. The Subordinate's side is ASSUMED to be
// a flow the automaton accepts; the requester's side is then PROVEN to be
// one: the Home turns any correct Subordinate into a correct Home.
//
// What the requester sees is built in the order the Home's tasks send it,
// with the freedom the links give: the RSP and DAT channels are not ordered
// with respect to each other, so a read's ReadReceipt and RespSepData are
// interleaved freely with its data, and with DWT the Home's Comp freely with
// the Subordinate's DBIDResp and the requester's data. That order itself is
// the class's, not the plan's: chi_flow_check checks it in every simulation.
`include "svunit_defines.svh"

`ifndef FW_SAMPLES
`define FW_SAMPLES 256
`endif

module chi_home_plan_unit_test;
    import svunit_pkg::svunit_testcase;
    import chi_types_pkg::*;
    import chi_flow_tables_pkg::*;
    import chi_flow_fsm_pkg::*;
    import chi_home_plan_pkg::*;
    import chi_spec_oracle_pkg::*;

    string name = "chi_home_plan_ut";
    svunit_testcase svunit_ut;

    function void build();
        svunit_ut = new(name);
    endfunction

    task setup();
        svunit_ut.setup();
    endtask

    task teardown();
        svunit_ut.teardown();
    endtask

    // Everything outside the Home: the Subordinate's answer, the requester's
    // write data, and the order in which the requester receives.
    typedef struct packed {
        bit [7:0]     err;        // read data RespErr, 2 bits per DataID
        bit [2:0]     resp;       // read data Resp
        bit           sep;        // the SN answers a read with RespSepData + DataSepResp
        chi_resperr_e rsd_err;    // ... its RespSepData's RespErr
        bit           comb;       // the SN answers a write with CompDBIDResp
        chi_resperr_e dbid_err;
        chi_resperr_e comp_err;
        bit           rn_cancel;  // the requester cancels its write data
        bit [7:0]     ilv;        // at the requester: 1 = the RSP queue goes next
    } env_t;

    typedef struct packed {
        chi_ff_state_t s;
        bit            clean;     // no violation flagged so far
        chi_ff_why_t   why;       // the violations flagged so far
    } run_t;

    function automatic chi_resperr_e err_of(env_t e, int i);
        return chi_resperr_e'(e.err[2 * i +: 2]);
    endfunction

    // The line bytes a packet with this DataID carries (B2.9.4), as in
    // chi_flow_fsm_unit_test.
    function automatic bit [63:0] cov_of(int id, bit [3:0] ids_expected);
        if (ids_expected == 4'b1111) return 64'hffff << (16 * id);
        if (ids_expected == 4'b0101) return 64'hffff_ffff << (16 * id);
        return '1;
    endfunction

    function automatic chi_ff_msg_t rsp(chi_rsp_opcode_e op, chi_resperr_e e, bit from_tgt,
                                        bit via_dwt);
        chi_ff_msg_t m = '0;
        m.rsp_op   = op;
        m.resp_err = e;
        m.from_tgt = from_tgt;
        m.via_dwt  = via_dwt;
        return m;
    endfunction

    function automatic chi_ff_msg_t dat(chi_dat_opcode_e op, chi_resperr_e e, bit [2:0] resp,
                                        int id, bit from_tgt, bit from_src, bit [63:0] be,
                                        bit [63:0] cov);
        chi_ff_msg_t m = '0;
        m.is_dat   = 1'b1;
        m.dat_op   = op;
        m.resp_err = e;
        m.resp     = resp;
        m.data_id  = 2'(id);
        m.from_tgt = from_tgt;
        m.from_src = from_src;
        m.be       = be;
        m.cov      = cov;
        return m;
    endfunction

    function automatic run_t go(run_t x, chi_ff_msg_t m);
        x.s = chi_ff_step(x.s, m);
        x.why |= x.s.why;
        if (x.s.why != '0) x.clean = 1'b0;
        return x;
    endfunction

    function automatic run_t start(chi_ff_req_t r);
        run_t x;
        x.s     = chi_ff_start(r);
        x.why   = x.s.why;
        x.clean = (x.s.why == '0);
        return x;
    endfunction

    // Two queues, each in order, merged as ilv says.
    function automatic run_t merge(run_t x, chi_ff_msg_t [1:0] a, int na,
                                   chi_ff_msg_t [5:0] b, int nb, bit [7:0] ilv);
        int ia = 0, ib = 0;
        for (int k = 0; k < 8; k++) begin
            if (ia < na && (ilv[k] || ib >= nb)) begin
                x = go(x, a[ia]);
                ia++;
            end else if (ib < nb) begin
                x = go(x, b[ib]);
                ib++;
            end
        end
        return x;
    endfunction

    // The request the Home sends the Subordinate for plan p.
    function automatic chi_ff_req_t sn_req(chi_ff_req_t r, chi_hp_plan_t p);
        chi_ff_req_t q = r;
        q.opcode       = p.sn_op;
        q.order        = p.sn_order;
        q.exp_comp_ack = 1'b0;
        q.allow_retry  = 1'b1;
        q.do_dwt       = p.dwt;
        q.from_home    = 1'b1;
        return q;
    endfunction

    // The Subordinate's side, in the Subordinate's order.
    function automatic run_t sn_side(chi_ff_req_t q, chi_hp_plan_t p, env_t e);
        run_t x = start(q);
        if (p.read) begin
            if (p.dmt) x = go(x, rsp(CHI_RSP_READ_RECEIPT, CHI_RESPERR_OK, 1'b1, 1'b0));
            if (e.sep) x = go(x, rsp(CHI_RSP_RESP_SEP_DATA, e.rsd_err, 1'b1, 1'b0));
            for (int i = 0; i < 4; i++)
                if (q.ids_expected[i])
                    x = go(x, dat(e.sep ? CHI_DAT_DATA_SEP_RESP : CHI_DAT_COMP_DATA, err_of(e, i),
                                  e.resp, i, 1'b1, 1'b0, '0, cov_of(i, q.ids_expected)));
        end else begin
            bit comb = e.comb && !p.dwt;
            x = go(x, rsp(comb ? CHI_RSP_COMP_DBID_RESP : CHI_RSP_DBID_RESP, e.dbid_err, 1'b1, p.dwt));
            // The data: from the Home, or with DWT from the requester.
            for (int i = 0; i < 4; i++)
                if (q.ids_expected[i]) begin
                    bit [63:0] cv = cov_of(i, q.ids_expected);
                    x = go(x, dat(e.rn_cancel ? CHI_DAT_WRITE_DATA_CANCEL : CHI_DAT_NON_COPY_BACK_WRITE_DATA,
                                  CHI_RESPERR_OK, 3'd0, i, 1'b0, !p.dwt,
                                  e.rn_cancel ? 64'd0 : (q.window & cv), cv));
                end
            if (!comb) x = go(x, rsp(CHI_RSP_COMP, e.comp_err, 1'b1, 1'b0));
        end
        return x;
    endfunction

    // The requester's side: what the Home (and, with DMT or DWT, the
    // Subordinate) sends it, its own write data, and its CompAck.
    function automatic run_t rn_side(chi_ff_req_t r, chi_hp_plan_t p, chi_resperr_e fault, env_t e);
        run_t x = start(r);
        chi_ff_msg_t [1:0] a = '0;
        chi_ff_msg_t [5:0] b = '0;
        int na = 0, nb = 0;
        if (p.retry) return go(x, rsp(CHI_RSP_RETRY_ACK, CHI_RESPERR_OK, 1'b1, 1'b0));
        if (p.read) begin
            if (p.receipt) begin
                a[na] = rsp(CHI_RSP_READ_RECEIPT, CHI_RESPERR_OK, 1'b1, 1'b0);
                na++;
            end
            if (p.sep && !p.dmt) begin
                a[na] = rsp(CHI_RSP_RESP_SEP_DATA, chi_hp_rsd_err(fault), 1'b1, 1'b0);
                na++;
            end
            for (int i = 0; i < 4; i++)
                if (r.ids_expected[i]) begin
                    bit [63:0] cv = cov_of(i, r.ids_expected);
                    if (p.dmt)          // the Subordinate's CompData, unchanged
                        b[nb] = dat(CHI_DAT_COMP_DATA, err_of(e, i), e.resp, i, 1'b0, 1'b0, '0, cv);
                    else
                        b[nb] = dat(chi_hp_rd_dat_op(p), chi_hp_rd_dat_err(p, fault, err_of(e, i)),
                                    p.local_err ? 3'd0 : e.resp, i, 1'b1, 1'b0, '0, cv);
                    nb++;
                end
        end else begin
            if (p.dwt) begin            // the Subordinate's DBIDResp; the Home's Comp is free
                b[nb] = rsp(CHI_RSP_DBID_RESP, e.dbid_err, 1'b0, 1'b0);
                a[na] = rsp(CHI_RSP_COMP, chi_hp_wr_comp_err(p, fault, e.comb, e.dbid_err, e.comp_err),
                            1'b1, 1'b0);
                na++;
            end else begin
                b[nb] = rsp(chi_hp_wr_dbid_op(p), chi_hp_wr_dbid_err(p, fault), 1'b1, 1'b0);
            end
            nb++;
            for (int i = 0; i < 4; i++)
                if (r.ids_expected[i]) begin
                    bit [63:0] cv = cov_of(i, r.ids_expected);
                    b[nb] = dat(e.rn_cancel ? CHI_DAT_WRITE_DATA_CANCEL : CHI_DAT_NON_COPY_BACK_WRITE_DATA,
                                CHI_RESPERR_OK, 3'd0, i, 1'b0, 1'b1,
                                e.rn_cancel ? 64'd0 : (r.window & cv), cv);
                    nb++;
                end
            // The Home's Comp after all the data (and the Subordinate's answer).
            if (!p.dwt && !p.comb) begin
                b[nb] = rsp(CHI_RSP_COMP, chi_hp_wr_comp_err(p, fault, e.comb, e.dbid_err, e.comp_err),
                            1'b1, 1'b0);
                nb++;
            end
        end
        x = merge(x, a, na, b, nb, e.ilv);
        if (r.exp_comp_ack) x = go(x, rsp(CHI_RSP_COMP_ACK, CHI_RESPERR_OK, 1'b0, 1'b0));
        return x;
    endfunction

    // One request through the Home: requester side `rn`, Subordinate side
    // `sn`, and whether the Subordinate is involved and answered correctly.
    `define HP_RUN \
        `FAIL_UNLESS(std::randomize(r, d, fault, e) with { \
            r.opcode inside {CHI_REQ_READ_NO_SNP, CHI_REQ_READ_ONCE, CHI_REQ_WRITE_NO_SNP_FULL, \
                             CHI_REQ_WRITE_NO_SNP_PTL, CHI_REQ_WRITE_UNIQUE_FULL, CHI_REQ_WRITE_UNIQUE_PTL}; \
            r.ids_expected inside {4'b1111, 4'b0101, 4'b0001}; \
            r.window == '1; \
            r.from_home == 0; \
            r.do_dwt == 0; \
            fault != CHI_RESPERR_EXOK;  /* set_error refuses it */ \
            e.rn_cancel -> (spec_cancel_ok(r.opcode, 1'b0) && !r.device); }) \
        p  = chi_hp_plan(r.opcode, r.order, r.exp_comp_ack, r.excl, r.allow_retry, fault, d); \
        q  = sn_req(r, p); \
        sn = sn_side(q, p, e); \
        sn_q_ok = start(q).clean; \
        sn_used = !p.retry && !p.local_err; \
        sn_ok   = !sn_used || (sn.clean && sn.s.done); \
        rn = rn_side(r, p, fault, e); \
        req_ok = start(r).clean;

    `define HP_VARS \
        chi_ff_req_t   r; \
        chi_hp_draw_t  d; \
        chi_resperr_e  fault; \
        env_t          e; \
        chi_hp_plan_t  p; \
        chi_ff_req_t   q; \
        run_t          rn, sn; \
        bit            sn_used, sn_ok, sn_q_ok, req_ok;

    `SVUNIT_TESTS_BEGIN

    // The Home asks the Subordinate only what it accepts: a request of the
    // right kind, Order and fields (B1.6, B2.7.5, B2.7.3).
    `SVTEST(home_sn_request_accepted)
        `HP_VARS
        repeat (`FW_SAMPLES) begin
            `HP_RUN
            `FAIL_IF(sn_used && !sn_q_ok)
        end
    `SVTEST_END

    // A request whose requester is correct and whose Subordinate answers
    // correctly gets a correct, complete flow from the Home.
    `SVTEST(home_requester_flow_accepted)
        `HP_VARS
        repeat (`FW_SAMPLES) begin
            `HP_RUN
            `FAIL_IF(req_ok && sn_ok && !rn.clean)
            `FAIL_IF(req_ok && sn_ok && !(rn.s.done || rn.s.retried))
        end
    `SVTEST_END

    // An Exclusive's result (EXOK = pass, B6.3.1) is the Subordinate's, whose
    // monitor it is: the Home neither invents nor loses a pass.
    `SVTEST(home_exclusive_result_is_the_sns)
        `HP_VARS
        repeat (`FW_SAMPLES) begin
            `HP_RUN
            `FAIL_IF(req_ok && sn_ok && sn_used && r.excl && rn.clean && rn.s.done &&
                     rn.s.seen_exok != sn.s.seen_exok)
        end
    `SVTEST_END

    // ... and its shape is one of the coverage goals (produced: true).
    `SVTEST(home_shape_is_a_goal)
        `HP_VARS
        repeat (`FW_SAMPLES) begin
            `HP_RUN
            `FAIL_IF(rn.clean && rn.s.done && !chi_ft_shape_goal(rn.s.shape))
        end
    `SVTEST_END

    // ---- covers (see chi_flow_fsm_unit_test) -----------------------------------------
`ifdef FW_FORMAL
    `define HP_COVER(name, cond) \
        `SVTEST(cover_home_``name) \
            `HP_VARS \
            repeat (`FW_SAMPLES) begin \
                `HP_RUN \
                `FAIL_IF(sn_ok && rn.clean && (cond)) \
            end \
        `SVTEST_END

    `HP_COVER(rd_home_compdata, rn.s.done && rn.s.shape == CHI_FT_RD_HOME_COMPDATA && sn_used)
    `HP_COVER(rd_home_sep,      rn.s.done && rn.s.shape == CHI_FT_RD_HOME_SEP && sn_used)
    `HP_COVER(rd_dmt_compdata,  rn.s.done && rn.s.shape == CHI_FT_RD_DMT_COMPDATA)
    `HP_COVER(wr_dbid_comp,     rn.s.done && rn.s.shape == CHI_FT_WR_DBID_COMP && sn_used)
    `HP_COVER(wr_compdbid,      rn.s.done && rn.s.shape == CHI_FT_WR_COMPDBID && sn_used)
    `HP_COVER(wr_dwt,           rn.s.done && rn.s.shape == CHI_FT_WR_DWT)
    `HP_COVER(retried,          rn.s.retried)
    `HP_COVER(rd_local_err,     rn.s.done && p.read && p.local_err)
    `HP_COVER(wr_local_err,     rn.s.done && !p.read && p.local_err)
    // The channel freedom is used: data overtakes the ReadReceipt, and the
    // Home's Comp overtakes the DWT DBIDResp.
    `HP_COVER(rd_data_first,    rn.s.done && p.read && p.receipt && e.ilv[0] == 1'b0)
    `HP_COVER(wr_dwt_comp_first, rn.s.done && p.dwt && e.ilv[0] == 1'b1)
`endif

    `SVUNIT_TESTS_END
endmodule
