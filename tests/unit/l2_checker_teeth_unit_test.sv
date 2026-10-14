// Checker teeth (design §7.2, l2_checker_teeth): feed chi_flow_check
// hand-built message sequences -- each legal but for one planted fault -- and
// require that exactly the rule it breaks fires. A legal sequence must give
// no error. The checker runs standalone (no links), so the suite is the same
// in every view.
`include "svunit_defines.svh"

module l2_checker_teeth_unit_test;
    import svunit_pkg::svunit_testcase;
    import chi_types_pkg::*;
    import fw_proto_chi_pkg::*;
    import chi_test_pkg::*;
    import chi_flow_tables_pkg::*;
    import chi_spec_oracle_pkg::*;

    string name = "l2_checker_teeth_ut";
    svunit_testcase svunit_ut;
    chi_flow_check chk;

    localparam chi_nodeid_t RN = 1, HN = 2, SN = 3;

    function void build();
        svunit_ut = new(name);
    endfunction

    task setup();
        svunit_ut.setup();
        chk = new("chk", null);       // 256-bit data: 64 bytes = DataID 0 and 2
    endtask

    task teardown();
        svunit_ut.teardown();
    endtask

    // ---- message builders (RN link: requests UP, completions DOWN) ----------
    function automatic void req(chi_req_opcode_e op, chi_txnid_t txn, chi_order_e order = CHI_ORDER_NONE,
                                bit ack = 0, bit allow_retry = 1, logic [3:0] pcrd = 0,
                                bit excl = 0);
        chi_msg m = new("rn", CHI_DIR_UP, CHI_CH_REQ);
        m.req = '0;
        m.req.src_id = RN; m.req.tgt_id = HN; m.req.txn_id = txn; m.req.opcode = op;
        m.req.sz.s.size = 3'd6; m.req.order = order; m.req.exp_comp_ack = ack;
        m.req.allow_retry = allow_retry; m.req.pcrd_type = pcrd; m.req.ex.excl = excl;
        chk.observe(m);
    endfunction

    // A Home-to-SN request (data returns to the Home).
    function automatic void req_hs(chi_req_opcode_e op, chi_txnid_t txn, chi_order_e order = CHI_ORDER_NONE,
                                   bit ack = 0);
        chi_msg m = new("rn", CHI_DIR_DOWN, CHI_CH_REQ);
        m.req = '0;
        m.req.src_id = HN; m.req.tgt_id = SN; m.req.txn_id = txn; m.req.opcode = op;
        m.req.sz.s.size = 3'd6; m.req.order = order; m.req.allow_retry = 1; m.req.exp_comp_ack = ack;
        m.req.rnid.return_nid = HN; m.req.rtxn.return_txn_id = txn;
        chk.observe(m);
    endfunction

    function automatic int unsigned hits(string rule);
        return chk.rule_hits.exists(rule) ? chk.rule_hits[rule] : 0;
    endfunction

    // ---- the spec, transcribed a second time ---------------------------------
    // The matrix tests below judge the checker against chi_spec_oracle_pkg,
    // written from the spec independently of tables/chi_flows.yaml, so a
    // wrong cell in either shows up as a mismatch (and the table-cell mutants
    // of table_teeth.py are killed here).
    localparam chi_req_opcode_e READS[2]  = '{CHI_REQ_READ_NO_SNP, CHI_REQ_READ_ONCE};
    localparam chi_req_opcode_e WRITES[4] = '{CHI_REQ_WRITE_NO_SNP_FULL, CHI_REQ_WRITE_NO_SNP_PTL,
                                              CHI_REQ_WRITE_UNIQUE_FULL, CHI_REQ_WRITE_UNIQUE_PTL};

    function automatic void rsp(chi_rsp_opcode_e op, chi_txnid_t txn, chi_txnid_t dbid = 0,
                                chi_dir_e dir = CHI_DIR_DOWN, chi_nodeid_t tgt = RN, chi_nodeid_t src = HN,
                                logic [3:0] pcrd = 0, chi_resperr_e e = CHI_RESPERR_OK);
        chi_msg m = new("rn", dir, CHI_CH_RSP);
        m.rsp = '0;
        m.rsp.tgt_id = tgt; m.rsp.src_id = src; m.rsp.txn_id = txn; m.rsp.opcode = op;
        m.rsp.db.dbid = dbid; m.rsp.pcrd_type = pcrd; m.rsp.resp_err = e;
        chk.observe(m);
    endfunction

    function automatic void dat(chi_dat_opcode_e op, chi_txnid_t txn, logic [1:0] id,
                                chi_dir_e dir = CHI_DIR_DOWN, chi_nodeid_t tgt = RN, chi_nodeid_t src = HN,
                                chi_txnid_t dbid = 0, logic [2:0] resp = 0,
                                chi_resperr_e e = CHI_RESPERR_OK, logic [63:0] be = 64'hffff_ffff);
        chi_msg m = new("rn", dir, CHI_CH_DAT);
        m.dat = '0;
        m.dat.tgt_id = tgt; m.dat.src_id = src; m.dat.txn_id = txn; m.dat.opcode = op;
        m.dat.data_id = id; m.dat.hnid.home_nid = HN; m.dat.dbid = dbid; m.dat.resp = resp;
        m.dat.resp_err = e;
        m.dat.be = (op == CHI_DAT_WRITE_DATA_CANCEL) ? '0 : be;
        chk.observe(m);
    endfunction

    // A snoop from the Home to the RN (the RN answers UP to (HN, TxnID)).
    function automatic void snp(chi_snp_opcode_e op, chi_txnid_t txn, bit ret = 0, bit dngsd = 1);
        chi_msg m = new("rn", CHI_DIR_DOWN, CHI_CH_SNP);
        m.snp = '0;
        m.snp.src_id = HN; m.snp.txn_id = txn; m.snp.opcode = op;
        m.snp.ret_to_src = ret; m.snp.do_not_go_to_sd = dngsd;
        chk.observe(m);
    endfunction

    // A snoop response UP from the RN.
    function automatic void snp_rsp(chi_txnid_t txn, logic [2:0] resp, chi_resperr_e e = CHI_RESPERR_OK);
        chi_msg m = new("rn", CHI_DIR_UP, CHI_CH_RSP);
        m.rsp = '0;
        m.rsp.tgt_id = HN; m.rsp.src_id = RN; m.rsp.txn_id = txn; m.rsp.opcode = CHI_RSP_SNP_RESP;
        m.rsp.resp = resp; m.rsp.resp_err = e;
        chk.observe(m);
    endfunction

    // Snoop data UP from the RN.
    function automatic void snp_dat(chi_dat_opcode_e op, chi_txnid_t txn, logic [1:0] id, logic [2:0] resp,
                                    chi_resperr_e e = CHI_RESPERR_OK, logic [63:0] be = 64'hffff_ffff);
        dat(op, txn, id, CHI_DIR_UP, HN, RN, 0, resp, e, be);
    endfunction

    // A legal full-line read and write (the control).
    function automatic void legal_read(chi_txnid_t t);
        req(CHI_REQ_READ_NO_SNP, t);
        dat(CHI_DAT_COMP_DATA, t, 0);
        dat(CHI_DAT_COMP_DATA, t, 2);
    endfunction

    function automatic void legal_write(chi_txnid_t t, chi_txnid_t dbid);
        req(CHI_REQ_WRITE_NO_SNP_FULL, t);
        rsp(CHI_RSP_DBID_RESP, t, dbid);
        dat(CHI_DAT_NON_COPY_BACK_WRITE_DATA, dbid, 0, CHI_DIR_UP, HN, RN);
        dat(CHI_DAT_NON_COPY_BACK_WRITE_DATA, dbid, 2, CHI_DIR_UP, HN, RN);
        rsp(CHI_RSP_COMP, t);
    endfunction

    // The last violation reported is rule R (SVUnit stringifies its
    // expression, so the literal goes through a variable).
    `define EXPECT_RULE(R) \
        begin \
            string want_rule = R; \
            if (chk.last_rule != want_rule) \
                $display("expected %s, last error: '%s'", want_rule, chk.last_error); \
            `FAIL_UNLESS(chk.n_errors > 0) \
            `FAIL_UNLESS(chk.last_rule == want_rule) \
        end

    `SVUNIT_TESTS_BEGIN

    `SVTEST(legal_flows_pass)
        legal_read(1);
        legal_write(2, 7);
        req(CHI_REQ_READ_ONCE, 3, CHI_ORDER_REQ, 1);
        rsp(CHI_RSP_READ_RECEIPT, 3);
        rsp(CHI_RSP_RESP_SEP_DATA, 3, 9);
        dat(CHI_DAT_DATA_SEP_RESP, 3, 2);
        dat(CHI_DAT_DATA_SEP_RESP, 3, 0);
        rsp(CHI_RSP_COMP_ACK, 9, 0, CHI_DIR_UP, HN, RN);
        // retry: grant first, then RetryAck, then the credited resend
        req(CHI_REQ_READ_NO_SNP, 4);
        rsp(CHI_RSP_PCRD_GRANT, 0, 0, CHI_DIR_DOWN, RN, HN, 4'd3);
        rsp(CHI_RSP_RETRY_ACK, 4, 0, CHI_DIR_DOWN, RN, HN, 4'd3);
        req(CHI_REQ_READ_NO_SNP, 4, CHI_ORDER_NONE, 0, 0, 4'd3);
        dat(CHI_DAT_COMP_DATA, 4, 0);
        dat(CHI_DAT_COMP_DATA, 4, 2);
        // DMT: CompData from the SN, unordered
        req(CHI_REQ_READ_NO_SNP, 5);
        dat(CHI_DAT_COMP_DATA, 5, 2, CHI_DIR_DOWN, RN, SN);
        dat(CHI_DAT_COMP_DATA, 5, 0, CHI_DIR_DOWN, RN, SN);
        // DWT: DBIDResp from the SN, data to the SN, Comp from the Home
        req(CHI_REQ_WRITE_NO_SNP_PTL, 6);
        rsp(CHI_RSP_DBID_RESP, 6, 11, CHI_DIR_DOWN, RN, SN);
        dat(CHI_DAT_NON_COPY_BACK_WRITE_DATA, 11, 0, CHI_DIR_UP, SN, RN, 0, 0, CHI_RESPERR_OK, 32'h0f0f);
        dat(CHI_DAT_NON_COPY_BACK_WRITE_DATA, 11, 2, CHI_DIR_UP, SN, RN, 0, 0, CHI_RESPERR_OK, 32'h0);
        rsp(CHI_RSP_COMP, 6);
        // a write with CompAck, cancelled, CompAck before Comp (B2.3.2.1 3b1)
        req(CHI_REQ_WRITE_UNIQUE_PTL, 7, CHI_ORDER_NONE, 1);
        rsp(CHI_RSP_DBID_RESP, 7, 12);
        dat(CHI_DAT_WRITE_DATA_CANCEL, 12, 0, CHI_DIR_UP, HN, RN);
        dat(CHI_DAT_WRITE_DATA_CANCEL, 12, 2, CHI_DIR_UP, HN, RN);
        rsp(CHI_RSP_COMP_ACK, 12, 0, CHI_DIR_UP, HN, RN);
        rsp(CHI_RSP_COMP, 7);
        // NDERR in every packet; CompAck after the first CompData (B2.3.1.2)
        req(CHI_REQ_READ_ONCE, 8, CHI_ORDER_NONE, 1);
        dat(CHI_DAT_COMP_DATA, 8, 0, CHI_DIR_DOWN, RN, HN, 13, 0, CHI_RESPERR_NDERR);
        rsp(CHI_RSP_COMP_ACK, 13, 0, CHI_DIR_UP, HN, RN);
        dat(CHI_DAT_COMP_DATA, 8, 2, CHI_DIR_DOWN, RN, HN, 13, 0, CHI_RESPERR_NDERR);
        `FAIL_UNLESS_EQUAL(chk.check_quiescent(), 0)
        `FAIL_UNLESS_EQUAL(chk.n_errors, 0)
        `FAIL_UNLESS_EQUAL(chk.n_txns_done, 8)
        `FAIL_UNLESS_EQUAL(chk.shape_hits[CHI_FT_RD_DMT_COMPDATA], 1)
        `FAIL_UNLESS_EQUAL(chk.shape_hits[CHI_FT_RD_HOME_SEP], 1)
        `FAIL_UNLESS_EQUAL(chk.shape_hits[CHI_FT_WR_DWT], 1)
        `FAIL_UNLESS_EQUAL(chk.shape_hits[CHI_FT_WR_DBID_COMP], 2)
        `FAIL_UNLESS_EQUAL(chk.n_retried, 1)
    `SVTEST_END

    `SVTEST(r1_duplicate_txnid)
        req(CHI_REQ_READ_NO_SNP, 5);
        req(CHI_REQ_WRITE_NO_SNP_FULL, 5);
        `EXPECT_RULE("R1")
    `SVTEST_END

    `SVTEST(r2_response_for_nothing)
        rsp(CHI_RSP_COMP, 6);
        `EXPECT_RULE("R2")
    `SVTEST_END

    `SVTEST(r3_comp_for_a_read)
        req(CHI_REQ_READ_NO_SNP, 1);
        rsp(CHI_RSP_COMP, 1);
        `EXPECT_RULE("R3")
    `SVTEST_END

    // A response or data packet of the other class, aimed at a transaction.
    `SVTEST(r3_wrong_class_messages)
        chi_rsp_opcode_e wr_rsp[3] = '{CHI_RSP_DBID_RESP, CHI_RSP_DBID_RESP_ORD, CHI_RSP_COMP_DBID_RESP};
        chi_rsp_opcode_e rd_rsp[2] = '{CHI_RSP_READ_RECEIPT, CHI_RSP_RESP_SEP_DATA};
        chi_dat_opcode_e wr_dat[2] = '{CHI_DAT_NON_COPY_BACK_WRITE_DATA, CHI_DAT_WRITE_DATA_CANCEL};
        chi_dat_opcode_e rd_dat[2] = '{CHI_DAT_COMP_DATA, CHI_DAT_DATA_SEP_RESP};
        foreach (wr_rsp[i]) begin
            chk.reset();
            req(CHI_REQ_READ_NO_SNP, 1);
            rsp(wr_rsp[i], 1, 7);
            `EXPECT_RULE("R3")
        end
        foreach (rd_rsp[i]) begin
            chk.reset();
            req(CHI_REQ_WRITE_NO_SNP_FULL, 1);
            rsp(rd_rsp[i], 1, 7);
            `EXPECT_RULE("R3")
        end
        foreach (wr_dat[i]) begin
            chk.reset();
            req(CHI_REQ_READ_NO_SNP, 1);
            dat(wr_dat[i], 1, 0);                               // to the reader, its TxnID
            `EXPECT_RULE("R3")
        end
        foreach (rd_dat[i]) begin
            chk.reset();
            req(CHI_REQ_WRITE_NO_SNP_FULL, 1);
            rsp(CHI_RSP_DBID_RESP, 1, 7);
            dat(rd_dat[i], 7, 0, CHI_DIR_UP, HN, RN);           // to the DBID-giver, TxnID = DBID
            `EXPECT_RULE("R3")
        end
    `SVTEST_END

    `SVTEST(r4_receipt_without_order)
        req(CHI_REQ_READ_NO_SNP, 1);
        rsp(CHI_RSP_READ_RECEIPT, 1);
        `EXPECT_RULE("R4")
    `SVTEST_END

    `SVTEST(r5_wrong_or_repeated_dataid)
        req(CHI_REQ_READ_NO_SNP, 1);
        dat(CHI_DAT_COMP_DATA, 1, 1);         // 256-bit link: DataID 1 is not a packet
        `EXPECT_RULE("R5")
        chk.reset();
        req(CHI_REQ_READ_NO_SNP, 1);
        dat(CHI_DAT_COMP_DATA, 1, 0);
        dat(CHI_DAT_COMP_DATA, 1, 0);         // same packet twice
        `EXPECT_RULE("R5")
    `SVTEST_END

    `SVTEST(r6_write_data_before_dbid)
        req(CHI_REQ_WRITE_NO_SNP_FULL, 1);
        dat(CHI_DAT_NON_COPY_BACK_WRITE_DATA, 7, 0, CHI_DIR_UP, HN, RN);
        `EXPECT_RULE("R6")
    `SVTEST_END

    `SVTEST(r6_write_data_to_wrong_target)
        req(CHI_REQ_WRITE_NO_SNP_FULL, 1);
        rsp(CHI_RSP_DBID_RESP, 1, 7);
        dat(CHI_DAT_NON_COPY_BACK_WRITE_DATA, 7, 0, CHI_DIR_UP, 3, RN);   // to node 3, DBID came from HN
        `EXPECT_RULE("R6")
    `SVTEST_END

    `SVTEST(r7_compack_not_expected)
        legal_read(1);
        rsp(CHI_RSP_COMP_ACK, 0, 0, CHI_DIR_UP, HN, RN);
        `EXPECT_RULE("R7")
    `SVTEST_END

    `SVTEST(r7_compack_too_early)
        req(CHI_REQ_READ_NO_SNP, 1, CHI_ORDER_NONE, 1);
        rsp(CHI_RSP_COMP_ACK, 4, 0, CHI_DIR_UP, HN, RN);    // before any data
        `EXPECT_RULE("R7")
    `SVTEST_END

    `SVTEST(r8_retry_when_not_allowed)
        req(CHI_REQ_READ_NO_SNP, 1, CHI_ORDER_NONE, 0, 0, 4'd0);   // AllowRetry=0, no credit
        `EXPECT_RULE("R8")
        chk.reset();
        rsp(CHI_RSP_PCRD_GRANT, 0, 0, CHI_DIR_DOWN, RN, HN, 4'd0);
        req(CHI_REQ_READ_NO_SNP, 1, CHI_ORDER_NONE, 0, 0, 4'd0);   // credited: fine
        `FAIL_UNLESS_EQUAL(chk.n_errors, 0)
        rsp(CHI_RSP_RETRY_ACK, 1);                                    // ...but retried again
        `EXPECT_RULE("R8")
    `SVTEST_END

    // ---- found by the transaction-level proofs (tests/formal_tl) ---------------
    `SVTEST(r8_retry_after_accept)
        req(CHI_REQ_READ_NO_SNP, 1, CHI_ORDER_REQ, 1);
        rsp(CHI_RSP_READ_RECEIPT, 1);
        rsp(CHI_RSP_RETRY_ACK, 1);                     // B2.7.5.1: no RetryAck after a receipt
        `EXPECT_RULE("R8")
    `SVTEST_END

    `SVTEST(r8_retry_and_grant_fields)
        req(CHI_REQ_READ_NO_SNP, 1);
        rsp(CHI_RSP_RETRY_ACK, 1, 0, CHI_DIR_DOWN, RN, HN, 4'd0, CHI_RESPERR_DERR);   // B4.5.4
        `EXPECT_RULE("R8")
        chk.reset();
        rsp(CHI_RSP_PCRD_GRANT, 0, 0, CHI_DIR_DOWN, RN, HN, 4'd0, CHI_RESPERR_NDERR);
        `EXPECT_RULE("R8")
    `SVTEST_END

    `SVTEST(r13_read_mixed)
        req(CHI_REQ_READ_NO_SNP, 1);
        dat(CHI_DAT_COMP_DATA, 1, 0);
        rsp(CHI_RSP_RESP_SEP_DATA, 1);                 // B2.3.1.2: one shape per read
        `EXPECT_RULE("R13")
    `SVTEST_END

    `SVTEST(r5_second_rsp_sep)
        req(CHI_REQ_READ_NO_SNP, 1);
        rsp(CHI_RSP_RESP_SEP_DATA, 1);
        rsp(CHI_RSP_RESP_SEP_DATA, 1);
        `EXPECT_RULE("R5")
    `SVTEST_END

    // Each request of the subset from a Home to an SN, against spec_to_sn_ok
    // (B1.6: an SN takes Non-snoopable requests only).
    `SVTEST(r3_to_subordinate_matrix)
        chi_req_opcode_e ops[6] = '{CHI_REQ_READ_NO_SNP, CHI_REQ_READ_ONCE, CHI_REQ_WRITE_NO_SNP_FULL,
                                    CHI_REQ_WRITE_NO_SNP_PTL, CHI_REQ_WRITE_UNIQUE_FULL, CHI_REQ_WRITE_UNIQUE_PTL};
        int bad = 0;
        foreach (ops[i]) begin
            chk.reset();
            req_hs(ops[i], 1);
            if ((hits("R3") != 0) == spec_to_sn_ok(ops[i])) begin
                $display("R3 to SN %s: flagged=%0d", ops[i].name(), hits("R3") != 0);
                bad++;
            end
        end
        `FAIL_UNLESS_EQUAL(bad, 0)
    `SVTEST_END

    // Each request of the subset with Excl=1, against spec_excl_ok (B13.10.27).
    `SVTEST(r3_excl_matrix)
        chi_req_opcode_e ops[6] = '{CHI_REQ_READ_NO_SNP, CHI_REQ_READ_ONCE, CHI_REQ_WRITE_NO_SNP_FULL,
                                    CHI_REQ_WRITE_NO_SNP_PTL, CHI_REQ_WRITE_UNIQUE_FULL, CHI_REQ_WRITE_UNIQUE_PTL};
        int bad = 0;
        foreach (ops[i]) begin
            chk.reset();
            req(ops[i], 1, CHI_ORDER_NONE, 0, 1, 0, 1);
            if ((hits("R3") != 0) == spec_excl_ok(ops[i])) begin
                $display("R3 Excl %s: flagged=%0d", ops[i].name(), hits("R3") != 0);
                bad++;
            end
        end
        `FAIL_UNLESS_EQUAL(bad, 0)
    `SVTEST_END

    `SVTEST(r13_exclusive_read)
        // B6.3.1: no separate responses for an Exclusive ReadNoSnp ...
        req(CHI_REQ_READ_NO_SNP, 1, CHI_ORDER_NONE, 0, 1, 0, 1);
        rsp(CHI_RSP_RESP_SEP_DATA, 1, 9);
        dat(CHI_DAT_DATA_SEP_RESP, 1, 0);
        dat(CHI_DAT_DATA_SEP_RESP, 1, 2);
        `EXPECT_RULE("R13")
        chk.reset();
        // ... and no DMT if it passes; DMT for one that fails is permitted.
        req(CHI_REQ_READ_NO_SNP, 2, CHI_ORDER_NONE, 0, 1, 0, 1);
        dat(CHI_DAT_COMP_DATA, 2, 0, CHI_DIR_DOWN, RN, SN, 9, 0, CHI_RESPERR_EXOK);
        dat(CHI_DAT_COMP_DATA, 2, 2, CHI_DIR_DOWN, RN, SN, 9, 0, CHI_RESPERR_EXOK);
        `EXPECT_RULE("R13")
        chk.reset();
        req(CHI_REQ_READ_NO_SNP, 3, CHI_ORDER_NONE, 0, 1, 0, 1);
        dat(CHI_DAT_COMP_DATA, 3, 0, CHI_DIR_DOWN, RN, SN, 9);
        dat(CHI_DAT_COMP_DATA, 3, 2, CHI_DIR_DOWN, RN, SN, 9);
        `FAIL_UNLESS_EQUAL(chk.n_errors, 0)
        chk.reset();
        req(CHI_REQ_READ_NO_SNP, 4, CHI_ORDER_NONE, 0, 1, 0, 1);
        dat(CHI_DAT_COMP_DATA, 4, 0, CHI_DIR_DOWN, RN, HN, 9, 0, CHI_RESPERR_EXOK);
        dat(CHI_DAT_COMP_DATA, 4, 2, CHI_DIR_DOWN, RN, HN, 9, 0, CHI_RESPERR_EXOK);
        `FAIL_UNLESS_EQUAL(chk.n_errors, 0)
        chk.reset();
        // An ordered one that passes: the ReadReceipt's OK is not a result
        // (Table B9.2), so it does not mix with the EXOK (B9.1.2).
        req(CHI_REQ_READ_NO_SNP, 5, CHI_ORDER_REQ, 0, 1, 0, 1);
        rsp(CHI_RSP_READ_RECEIPT, 5);
        dat(CHI_DAT_COMP_DATA, 5, 0, CHI_DIR_DOWN, RN, HN, 9, 0, CHI_RESPERR_EXOK);
        dat(CHI_DAT_COMP_DATA, 5, 2, CHI_DIR_DOWN, RN, HN, 9, 0, CHI_RESPERR_EXOK);
        `FAIL_UNLESS_EQUAL(chk.n_errors, 0)
    `SVTEST_END

    `SVTEST(r7_home_expects_compack)
        req_hs(CHI_REQ_READ_NO_SNP, 1, CHI_ORDER_NONE, 1);   // B2.7.3
        `EXPECT_RULE("R7")
    `SVTEST_END

    `SVTEST(r9_missing_compack_and_unused_credit)
        req(CHI_REQ_READ_NO_SNP, 1, CHI_ORDER_NONE, 1);
        dat(CHI_DAT_COMP_DATA, 1, 0, CHI_DIR_DOWN, RN, HN, 4);
        dat(CHI_DAT_COMP_DATA, 1, 2, CHI_DIR_DOWN, RN, HN, 4);
        `FAIL_UNLESS(chk.check_quiescent() == 1)        // the CompAck never came
        `EXPECT_RULE("R9")
        chk.reset();
        rsp(CHI_RSP_PCRD_GRANT, 0, 0, CHI_DIR_DOWN, RN, HN, 4'd2);
        `FAIL_UNLESS(chk.check_quiescent() == 1)        // a credit nobody used
        `EXPECT_RULE("R9")
    `SVTEST_END

    `SVTEST(r10_reserved_order_from_rn)
        req(CHI_REQ_READ_NO_SNP, 1, CHI_ORDER_REQ_ACCEPTED);   // HN-to-SN only (Table B2.9)
        `EXPECT_RULE("R10")
    `SVTEST_END

    // Every (request, Order) on both request paths, against spec_order_ok.
    `SVTEST(r10_order_matrix)
        chi_order_e ords[4] = '{CHI_ORDER_NONE, CHI_ORDER_REQ_ACCEPTED, CHI_ORDER_REQ, CHI_ORDER_ENDPOINT};
        chi_req_opcode_e ops[6] = '{CHI_REQ_READ_NO_SNP, CHI_REQ_READ_ONCE, CHI_REQ_WRITE_NO_SNP_FULL,
                                    CHI_REQ_WRITE_NO_SNP_PTL, CHI_REQ_WRITE_UNIQUE_FULL, CHI_REQ_WRITE_UNIQUE_PTL};
        int bad = 0;
        for (int h = 0; h < 2; h++) foreach (ops[i]) foreach (ords[o]) begin
            bit flagged;
            chk.reset();
            if (h) req_hs(ops[i], 1, ords[o]);
            else   req(ops[i], 1, ords[o]);
            flagged = hits("R10") != 0;
            if (flagged == spec_order_ok(ords[o], h)) begin
                $display("R10 %s %s from %s: flagged=%0d", ops[i].name(), ords[o].name(), h ? "Home" : "RN", flagged);
                bad++;
            end
        end
        `FAIL_UNLESS_EQUAL(bad, 0)
    `SVTEST_END

    `SVTEST(r11_resperr)
        req(CHI_REQ_READ_ONCE, 1);
        dat(CHI_DAT_COMP_DATA, 1, 0, CHI_DIR_DOWN, RN, HN, 0, 0, CHI_RESPERR_EXOK);  // no EXOK for ReadOnce
        `EXPECT_RULE("R11")
        chk.reset();
        req(CHI_REQ_READ_NO_SNP, 1);
        dat(CHI_DAT_COMP_DATA, 1, 0, CHI_DIR_DOWN, RN, HN, 0, 0, CHI_RESPERR_NDERR);
        dat(CHI_DAT_COMP_DATA, 1, 2);                                   // NDERR in one packet only
        `EXPECT_RULE("R11")
        chk.reset();
        req(CHI_REQ_WRITE_NO_SNP_FULL, 1);
        rsp(CHI_RSP_DBID_RESP, 1, 7, CHI_DIR_DOWN, RN, HN, 0, CHI_RESPERR_DERR);   // DBIDResp is OK only
        `EXPECT_RULE("R11")
    `SVTEST_END

    // Every (request, message, RespErr), against spec_resperr_ok. Excl is set
    // so that the per-message tables alone decide EXOK.
    `SVTEST(r11_resperr_matrix)
        chi_resperr_e errs[4] = '{CHI_RESPERR_OK, CHI_RESPERR_EXOK, CHI_RESPERR_DERR, CHI_RESPERR_NDERR};
        msg_e rd_msgs[3] = '{M_COMP_DATA, M_DSR, M_RSD};
        msg_e wr_msgs[4] = '{M_COMP, M_COMP_DBID, M_NCB, M_WDC};
        int bad = 0, n = 0;
        foreach (READS[i]) foreach (rd_msgs[j]) foreach (errs[k]) begin
            chi_resperr_e e = errs[k];
            chk.reset();
            req(READS[i], 1, CHI_ORDER_NONE, 0, 1, 0, 1);
            case (rd_msgs[j])
                M_COMP_DATA: dat(CHI_DAT_COMP_DATA, 1, 0, CHI_DIR_DOWN, RN, HN, 0, 0, e);
                M_DSR:       dat(CHI_DAT_DATA_SEP_RESP, 1, 0, CHI_DIR_DOWN, RN, HN, 0, 0, e);
                default:     rsp(CHI_RSP_RESP_SEP_DATA, 1, 0, CHI_DIR_DOWN, RN, HN, 0, e);
            endcase
            n++;
            if ((hits("R11") != 0) == spec_resperr_ok(READS[i], rd_msgs[j], e)) begin
                $display("R11 %s %s %s: flagged=%0d", READS[i].name(), rd_msgs[j].name(), e.name(), hits("R11") != 0);
                bad++;
            end
        end
        foreach (WRITES[i]) foreach (wr_msgs[j]) foreach (errs[k]) begin
            chi_resperr_e e = errs[k];
            chk.reset();
            req(WRITES[i], 1, CHI_ORDER_NONE, 0, 1, 0, 1);
            case (wr_msgs[j])
                M_COMP_DBID: rsp(CHI_RSP_COMP_DBID_RESP, 1, 7, CHI_DIR_DOWN, RN, HN, 0, e);
                M_COMP: begin
                    rsp(CHI_RSP_DBID_RESP, 1, 7);
                    rsp(CHI_RSP_COMP, 1, 0, CHI_DIR_DOWN, RN, HN, 0, e);
                end
                default: begin
                    rsp(CHI_RSP_DBID_RESP, 1, 7);
                    dat(wr_msgs[j] == M_NCB ? CHI_DAT_NON_COPY_BACK_WRITE_DATA : CHI_DAT_WRITE_DATA_CANCEL,
                        7, 0, CHI_DIR_UP, HN, RN, 0, 0, e);
                end
            endcase
            n++;
            if ((hits("R11") != 0) == spec_resperr_ok(WRITES[i], wr_msgs[j], e)) begin
                $display("R11 %s %s %s: flagged=%0d", WRITES[i].name(), wr_msgs[j].name(), e.name(), hits("R11") != 0);
                bad++;
            end
        end
        `FAIL_UNLESS_EQUAL(n, 88)
        `FAIL_UNLESS_EQUAL(bad, 0)
    `SVTEST_END

    // B6.3.1: EXOK only for a request with Excl; an exclusive write's
    // DBIDResp (OK) does not count as mixing OK with EXOK.
    `SVTEST(r11_exok)
        req(CHI_REQ_READ_NO_SNP, 1);
        dat(CHI_DAT_COMP_DATA, 1, 0, CHI_DIR_DOWN, RN, HN, 0, 0, CHI_RESPERR_EXOK);
        `EXPECT_RULE("R11")
        chk.reset();
        req(CHI_REQ_WRITE_NO_SNP_FULL, 1, CHI_ORDER_NONE, 0, 1, 0, 1);
        rsp(CHI_RSP_DBID_RESP, 1, 7);
        dat(CHI_DAT_NON_COPY_BACK_WRITE_DATA, 7, 0, CHI_DIR_UP, HN, RN);
        dat(CHI_DAT_NON_COPY_BACK_WRITE_DATA, 7, 2, CHI_DIR_UP, HN, RN);
        rsp(CHI_RSP_COMP, 1, 0, CHI_DIR_DOWN, RN, HN, 0, CHI_RESPERR_EXOK);
        `FAIL_UNLESS_EQUAL(chk.check_quiescent(), 0)
        `FAIL_UNLESS_EQUAL(chk.n_errors, 0)
    `SVTEST_END

    `SVTEST(r12_write_data)
        req(CHI_REQ_WRITE_NO_SNP_FULL, 1);
        rsp(CHI_RSP_DBID_RESP, 1, 7);
        dat(CHI_DAT_NON_COPY_BACK_WRITE_DATA, 7, 0, CHI_DIR_UP, HN, RN, 0, 0, CHI_RESPERR_OK, 32'hfffe);  // Full, a BE clear
        `EXPECT_RULE("R12")
        chk.reset();
        req(CHI_REQ_WRITE_NO_SNP_FULL, 1);
        rsp(CHI_RSP_DBID_RESP, 1, 7);
        dat(CHI_DAT_WRITE_DATA_CANCEL, 7, 0, CHI_DIR_UP, HN, RN);   // an RN may not cancel a Full write
        `EXPECT_RULE("R12")
        chk.reset();
        req(CHI_REQ_WRITE_NO_SNP_PTL, 1);
        rsp(CHI_RSP_DBID_RESP, 1, 7);
        dat(CHI_DAT_WRITE_DATA_CANCEL, 7, 0, CHI_DIR_UP, HN, RN);
        dat(CHI_DAT_NON_COPY_BACK_WRITE_DATA, 7, 2, CHI_DIR_UP, HN, RN);   // half cancelled
        `EXPECT_RULE("R12")
    `SVTEST_END

    // WriteDataCancel from each side for each write, and a Full write with a
    // byte disabled, against spec_cancel_ok and spec_full.
    `SVTEST(r12_write_data_matrix)
        int bad = 0;
        for (int h = 0; h < 2; h++) foreach (WRITES[i]) begin
            chk.reset();
            if (h) begin
                req_hs(WRITES[i], 1);
                rsp(CHI_RSP_DBID_RESP, 1, 7, CHI_DIR_UP, HN, SN);
                dat(CHI_DAT_WRITE_DATA_CANCEL, 7, 0, CHI_DIR_DOWN, SN, HN);
            end else begin
                req(WRITES[i], 1);
                rsp(CHI_RSP_DBID_RESP, 1, 7);
                dat(CHI_DAT_WRITE_DATA_CANCEL, 7, 0, CHI_DIR_UP, HN, RN);
            end
            if ((hits("R12") != 0) == spec_cancel_ok(WRITES[i], h)) begin
                $display("R12 cancel %s from %s: flagged=%0d", WRITES[i].name(), h ? "Home" : "RN", hits("R12") != 0);
                bad++;
            end
        end
        foreach (WRITES[i]) begin
            chk.reset();
            req(WRITES[i], 1);
            rsp(CHI_RSP_DBID_RESP, 1, 7);
            dat(CHI_DAT_NON_COPY_BACK_WRITE_DATA, 7, 0, CHI_DIR_UP, HN, RN, 0, 0, CHI_RESPERR_OK, 32'hfffe);
            if ((hits("R12") != 0) != spec_full(WRITES[i])) begin
                $display("R12 BE %s: flagged=%0d", WRITES[i].name(), hits("R12") != 0);
                bad++;
            end
        end
        `FAIL_UNLESS_EQUAL(bad, 0)
    `SVTEST_END

    // Complete reads by DMT and by separate responses, and DWT writes, for
    // every (Order, ExpCompAck), against spec_dmt_sep_ok.
    `SVTEST(r13_choice_matrix)
        chi_order_e ords[3] = '{CHI_ORDER_NONE, CHI_ORDER_REQ, CHI_ORDER_ENDPOINT};
        int bad = 0;
        foreach (ords[o]) for (int ack = 0; ack < 2; ack++) for (int c = 0; c < 3; c++) begin
            bit want_ok = (c == 2) ? !ack : spec_dmt_sep_ok(ords[o], ack);
            chk.reset();
            case (c)
                0: begin    // DMT: CompData from the SN
                    req(CHI_REQ_READ_NO_SNP, 1, ords[o], ack);
                    if (ords[o] != CHI_ORDER_NONE) rsp(CHI_RSP_READ_RECEIPT, 1);
                    dat(CHI_DAT_COMP_DATA, 1, 0, CHI_DIR_DOWN, RN, SN, 9);
                    dat(CHI_DAT_COMP_DATA, 1, 2, CHI_DIR_DOWN, RN, SN, 9);
                    if (ack) rsp(CHI_RSP_COMP_ACK, 9, 0, CHI_DIR_UP, HN, RN);
                end
                1: begin    // RespSepData + DataSepResp from the Home
                    req(CHI_REQ_READ_ONCE, 1, ords[o], ack);
                    rsp(CHI_RSP_RESP_SEP_DATA, 1, 9);
                    dat(CHI_DAT_DATA_SEP_RESP, 1, 0);
                    dat(CHI_DAT_DATA_SEP_RESP, 1, 2);
                    if (ack) rsp(CHI_RSP_COMP_ACK, 9, 0, CHI_DIR_UP, HN, RN);
                end
                default: begin  // DWT: DBIDResp from the SN, data to the SN
                    req(CHI_REQ_WRITE_NO_SNP_FULL, 1, ords[o], ack);
                    rsp(CHI_RSP_DBID_RESP, 1, 11, CHI_DIR_DOWN, RN, SN);
                    dat(CHI_DAT_NON_COPY_BACK_WRITE_DATA, 11, 0, CHI_DIR_UP, SN, RN);
                    dat(CHI_DAT_NON_COPY_BACK_WRITE_DATA, 11, 2, CHI_DIR_UP, SN, RN);
                    rsp(CHI_RSP_COMP, 1);
                end
            endcase
            if ((hits("R13") != 0) == want_ok) begin
                $display("R13 %s %s ack=%0d: flagged=%0d", c == 0 ? "DMT" : c == 1 ? "sep" : "DWT",
                         ords[o].name(), ack, hits("R13") != 0);
                bad++;
            end
            // A legal flow must also complete cleanly.
            if (want_ok && (chk.n_errors != 0 || chk.n_open() != 0)) begin
                $display("legal %0d %s ack=%0d: %s", c, ords[o].name(), ack, chk.last_error);
                bad++;
            end
        end
        `FAIL_UNLESS_EQUAL(bad, 0)
    `SVTEST_END

    `SVTEST(r13_forbidden_shape)
        // DMT for an ordered read without CompAck (Table B2.6)
        req(CHI_REQ_READ_NO_SNP, 1, CHI_ORDER_REQ);
        rsp(CHI_RSP_READ_RECEIPT, 1);
        dat(CHI_DAT_COMP_DATA, 1, 0, CHI_DIR_DOWN, RN, SN);
        dat(CHI_DAT_COMP_DATA, 1, 2, CHI_DIR_DOWN, RN, SN);
        `EXPECT_RULE("R13")
        chk.reset();
        // DWT for a write that wants a CompAck (B2.3.2.1 alt 1 has none)
        req(CHI_REQ_WRITE_NO_SNP_FULL, 1, CHI_ORDER_NONE, 1);
        rsp(CHI_RSP_DBID_RESP, 1, 7, CHI_DIR_DOWN, RN, SN);
        `EXPECT_RULE("R13")
    `SVTEST_END

    // K.03: a request with no flow-table entry (ReadNotSharedDirty), a
    // forwarding snoop and its response, and a WriteBackPtl with its DBID and
    // data are counted unchecked, not failed. A response that belongs to
    // nothing is still R2.
    `SVTEST(unchecked_not_failed)
        chi_msg m;
        string rs = "REQ CHI_REQ_READ_NOT_SHARED_DIRTY", cb = "DAT CHI_DAT_COPY_BACK_WRITE_DATA";
        req(CHI_REQ_READ_NOT_SHARED_DIRTY, 1, CHI_ORDER_NONE, 1);
        m = new("rn", CHI_DIR_DOWN, CHI_CH_SNP);
        m.snp = '0; m.snp.src_id = HN; m.snp.txn_id = 5; m.snp.opcode = CHI_SNP_SHARED_FWD;
        chk.observe(m);
        m = new("rn", CHI_DIR_UP, CHI_CH_RSP);
        m.rsp = '0; m.rsp.tgt_id = HN; m.rsp.src_id = RN; m.rsp.txn_id = 5; m.rsp.opcode = CHI_RSP_SNP_RESP_FWDED;
        chk.observe(m);
        dat(CHI_DAT_COMP_DATA, 1, 0, CHI_DIR_DOWN, RN, HN, 9);
        dat(CHI_DAT_COMP_DATA, 1, 2, CHI_DIR_DOWN, RN, HN, 9);
        rsp(CHI_RSP_COMP_ACK, 9, 0, CHI_DIR_UP, HN, RN);
        req(CHI_REQ_WRITE_BACK_PTL, 2);
        rsp(CHI_RSP_COMP_DBID_RESP, 2, 4);
        dat(CHI_DAT_COPY_BACK_WRITE_DATA, 4, 0, CHI_DIR_UP, HN, RN);
        dat(CHI_DAT_COPY_BACK_WRITE_DATA, 4, 2, CHI_DIR_UP, HN, RN);
        legal_read(3);
        `FAIL_UNLESS_EQUAL(chk.n_errors, 0)
        `FAIL_UNLESS_EQUAL(chk.n_unchecked, 10)
        `FAIL_UNLESS_EQUAL(chk.unchecked_hits[rs], 1)
        `FAIL_UNLESS_EQUAL(chk.unchecked_hits[cb], 2)
        `FAIL_UNLESS_EQUAL(chk.check_quiescent(), 0)
        rsp(CHI_RSP_COMP, 7);
        `EXPECT_RULE("R2")
        `FAIL_UNLESS_EQUAL(chk.n_unchecked, 10)
    `SVTEST_END

    // ---- the coherent subset (K.05) ------------------------------------------------
    localparam chi_req_opcode_e COH_READS[3] = '{CHI_REQ_READ_CLEAN, CHI_REQ_READ_SHARED, CHI_REQ_READ_UNIQUE};
    localparam chi_req_opcode_e DATALESS[6]  = '{CHI_REQ_CLEAN_UNIQUE, CHI_REQ_MAKE_UNIQUE, CHI_REQ_EVICT,
                                                CHI_REQ_CLEAN_SHARED, CHI_REQ_CLEAN_INVALID, CHI_REQ_MAKE_INVALID};
    localparam chi_req_opcode_e COPYBACKS[3] = '{CHI_REQ_WRITE_BACK_FULL, CHI_REQ_WRITE_CLEAN_FULL,
                                                CHI_REQ_WRITE_EVICT_FULL};
    localparam chi_snp_opcode_e SNOOPS[7] = '{CHI_SNP_ONCE, CHI_SNP_CLEAN, CHI_SNP_SHARED, CHI_SNP_UNIQUE,
                                              CHI_SNP_CLEAN_SHARED, CHI_SNP_CLEAN_INVALID, CHI_SNP_MAKE_INVALID};

    `SVTEST(legal_coherent_flows_pass)
        // ReadShared, CompData_UC, CompAck (B2.3.1.1)
        req(CHI_REQ_READ_SHARED, 1, CHI_ORDER_NONE, 1);
        dat(CHI_DAT_COMP_DATA, 1, 0, CHI_DIR_DOWN, RN, HN, 9, 3'd2);
        dat(CHI_DAT_COMP_DATA, 1, 2, CHI_DIR_DOWN, RN, HN, 9, 3'd2);
        rsp(CHI_RSP_COMP_ACK, 9, 0, CHI_DIR_UP, HN, RN);
        // ReadUnique by separate responses
        req(CHI_REQ_READ_UNIQUE, 2, CHI_ORDER_NONE, 1);
        rsp(CHI_RSP_RESP_SEP_DATA, 2, 10);
        dat(CHI_DAT_DATA_SEP_RESP, 2, 0);
        dat(CHI_DAT_DATA_SEP_RESP, 2, 2);
        rsp(CHI_RSP_COMP_ACK, 10, 0, CHI_DIR_UP, HN, RN);
        // CleanUnique: Comp_UC, CompAck to (Home, DBID) (B2.3.5 alt 2, B2.5.2)
        req(CHI_REQ_CLEAN_UNIQUE, 3, CHI_ORDER_NONE, 1);
        rsp(CHI_RSP_COMP, 3, 11);
        rsp(CHI_RSP_COMP_ACK, 11, 0, CHI_DIR_UP, HN, RN);
        // Evict and CleanShared: Comp only (B2.3.5 alt 1)
        req(CHI_REQ_EVICT, 4);
        rsp(CHI_RSP_COMP, 4);
        req(CHI_REQ_CLEAN_SHARED, 5);
        rsp(CHI_RSP_COMP, 5, 0, CHI_DIR_DOWN, RN, HN, 0, CHI_RESPERR_NDERR);
        // WriteBackFull: CompDBIDResp, CopyBackWriteData_UD_PD (B2.3.2.3 alt 2)
        req(CHI_REQ_WRITE_BACK_FULL, 6);
        rsp(CHI_RSP_COMP_DBID_RESP, 6, 12);
        dat(CHI_DAT_COPY_BACK_WRITE_DATA, 12, 0, CHI_DIR_UP, HN, RN, 0, 3'd6);
        dat(CHI_DAT_COPY_BACK_WRITE_DATA, 12, 2, CHI_DIR_UP, HN, RN, 0, 3'd6);
        // ... a stale one: CopyBackWriteData_I, every BE 0 (B2.9.3.1)
        req(CHI_REQ_WRITE_EVICT_FULL, 7);
        rsp(CHI_RSP_COMP_DBID_RESP, 7, 13);
        dat(CHI_DAT_COPY_BACK_WRITE_DATA, 13, 0, CHI_DIR_UP, HN, RN, 0, 3'd0, CHI_RESPERR_OK, '0);
        dat(CHI_DAT_COPY_BACK_WRITE_DATA, 13, 2, CHI_DIR_UP, HN, RN, 0, 3'd0, CHI_RESPERR_OK, '0);
        // ... CAH = 1: Comp, CompAck although ExpCompAck = 0 (alt 1a)
        req(CHI_REQ_WRITE_CLEAN_FULL, 8, CHI_ORDER_NONE, 0, 1, 0, 1);
        rsp(CHI_RSP_COMP, 8, 14);
        rsp(CHI_RSP_COMP_ACK, 14, 0, CHI_DIR_UP, HN, RN);
        // Snoops: SnpShared -> SnpResp_SC; SnpUnique -> SnpRespData_I_PD;
        // SnpCleanInvalid -> SnpRespDataPtl_I_PD with some bytes; SnpMakeInvalid
        // -> SnpResp_I; SnpOnce (DoNotGoToSD may be 0) -> SnpRespData_SD
        snp(CHI_SNP_SHARED, 20, 1);
        snp_rsp(20, 3'd1);
        snp(CHI_SNP_UNIQUE, 21);
        snp_dat(CHI_DAT_SNP_RESP_DATA, 21, 2, 3'd4);
        snp_dat(CHI_DAT_SNP_RESP_DATA, 21, 0, 3'd4);
        snp(CHI_SNP_CLEAN_INVALID, 22);
        snp_dat(CHI_DAT_SNP_RESP_DATA_PTL, 22, 0, 3'd4, CHI_RESPERR_OK, 32'h00ff);
        snp_dat(CHI_DAT_SNP_RESP_DATA_PTL, 22, 2, 3'd4, CHI_RESPERR_OK, 32'h0);
        snp(CHI_SNP_MAKE_INVALID, 23);
        snp_rsp(23, 3'd0, CHI_RESPERR_NDERR);
        snp(CHI_SNP_ONCE, 24, 0, 0);
        snp_dat(CHI_DAT_SNP_RESP_DATA, 24, 0, 3'd3);
        snp_dat(CHI_DAT_SNP_RESP_DATA, 24, 2, 3'd3);
        // a snoop TxnID is free again once answered
        snp(CHI_SNP_SHARED, 20);
        snp_rsp(20, 3'd0);
        `FAIL_UNLESS_EQUAL(chk.check_quiescent(), 0)
        if (chk.n_errors != 0) $display("unexpected: %s", chk.last_error);
        `FAIL_UNLESS_EQUAL(chk.n_errors, 0)
        `FAIL_UNLESS_EQUAL(chk.n_unchecked, 0)
        `FAIL_UNLESS_EQUAL(chk.n_txns_done, 8)
        `FAIL_UNLESS_EQUAL(chk.n_snps_done, 6)
        `FAIL_UNLESS_EQUAL(chk.shape_hits[CHI_FT_RD_HOME_COMPDATA], 1)
        `FAIL_UNLESS_EQUAL(chk.shape_hits[CHI_FT_RD_HOME_SEP], 1)
        `FAIL_UNLESS_EQUAL(chk.shape_hits[CHI_FT_DL_COMP], 3)
        `FAIL_UNLESS_EQUAL(chk.shape_hits[CHI_FT_CB_DATA], 2)
        `FAIL_UNLESS_EQUAL(chk.shape_hits[CHI_FT_CB_NO_DATA], 1)
    `SVTEST_END

    // ExpCompAck for every coherent request, against Table B2.8 (R7).
    `SVTEST(r7_ack_matrix)
        int bad = 0;
        foreach (COH_READS[i]) for (int a = 0; a < 2; a++) begin
            bit want = spec_ack_required(COH_READS[i]) && !a || spec_ack_forbidden(COH_READS[i]) && a;
            chk.reset();
            req(COH_READS[i], 1, CHI_ORDER_NONE, a);
            if ((hits("R7") != 0) != want) begin
                $display("R7 %s ack=%0d: flagged=%0d", COH_READS[i].name(), a, hits("R7") != 0);
                bad++;
            end
        end
        foreach (DATALESS[i]) for (int a = 0; a < 2; a++) begin
            bit want = spec_ack_required(DATALESS[i]) && !a || spec_ack_forbidden(DATALESS[i]) && a;
            chk.reset();
            req(DATALESS[i], 1, CHI_ORDER_NONE, a);
            if ((hits("R7") != 0) != want) begin
                $display("R7 %s ack=%0d: flagged=%0d", DATALESS[i].name(), a, hits("R7") != 0);
                bad++;
            end
        end
        `FAIL_UNLESS_EQUAL(bad, 0)
    `SVTEST_END

    `SVTEST(r7_dataless_and_copyback_ack)
        // CompAck for a CleanUnique before its Comp
        req(CHI_REQ_CLEAN_UNIQUE, 1, CHI_ORDER_NONE, 1);
        rsp(CHI_RSP_COMP_ACK, 0, 0, CHI_DIR_UP, HN, RN);
        `EXPECT_RULE("R7")
        chk.reset();
        // CompAck after a CopyBack's CompDBIDResp (B2.3.2.3: data, not CompAck)
        req(CHI_REQ_WRITE_BACK_FULL, 1, CHI_ORDER_NONE, 1);
        rsp(CHI_RSP_COMP_DBID_RESP, 1, 7);
        rsp(CHI_RSP_COMP_ACK, 7, 0, CHI_DIR_UP, HN, RN);
        `EXPECT_RULE("R7")
        chk.reset();
        // a CopyBack given Comp must send CompAck, even with ExpCompAck = 0
        req(CHI_REQ_WRITE_BACK_FULL, 1, CHI_ORDER_NONE, 0, 1, 0, 1);
        rsp(CHI_RSP_COMP, 1, 7);
        `FAIL_UNLESS_EQUAL(chk.n_errors, 0)
        `FAIL_UNLESS(chk.check_quiescent() == 1)
        `EXPECT_RULE("R9")
    `SVTEST_END

    // Table B2.13: Comp to a CopyBack only with CAH = 1, against the oracle.
    `SVTEST(r13_copyback_comp_matrix)
        int bad = 0;
        foreach (COPYBACKS[i]) for (int cah = 0; cah < 2; cah++) begin
            chk.reset();
            req(COPYBACKS[i], 1, CHI_ORDER_NONE, 0, 1, 0, cah);
            rsp(CHI_RSP_COMP, 1, 7);
            rsp(CHI_RSP_COMP_ACK, 7, 0, CHI_DIR_UP, HN, RN);
            if ((hits("R13") != 0) == spec_cb_comp_ok(COPYBACKS[i], cah)) begin
                $display("R13 %s CAH=%0d: flagged=%0d", COPYBACKS[i].name(), cah, hits("R13") != 0);
                bad++;
            end
            if (hits("R3") != 0) begin          // CAH is not Excl (B13.10.28)
                $display("R3 %s CAH=%0d: %s", COPYBACKS[i].name(), cah, chk.last_error);
                bad++;
            end
        end
        `FAIL_UNLESS_EQUAL(bad, 0)
    `SVTEST_END

    `SVTEST(r3_coherent_wrong_class)
        req(CHI_REQ_CLEAN_UNIQUE, 1, CHI_ORDER_NONE, 1);
        dat(CHI_DAT_COMP_DATA, 1, 0);                               // a Dataless request has no data
        `EXPECT_RULE("R3")
        chk.reset();
        req(CHI_REQ_WRITE_BACK_FULL, 1);
        rsp(CHI_RSP_DBID_RESP, 1, 7);                               // a CopyBack gets CompDBIDResp
        `EXPECT_RULE("R3")
        chk.reset();
        req(CHI_REQ_WRITE_BACK_FULL, 1);
        rsp(CHI_RSP_COMP_DBID_RESP, 1, 7);
        dat(CHI_DAT_NON_COPY_BACK_WRITE_DATA, 7, 0, CHI_DIR_UP, HN, RN);
        `EXPECT_RULE("R3")
        chk.reset();
        req(CHI_REQ_EVICT, 1);
        rsp(CHI_RSP_COMP, 1);
        rsp(CHI_RSP_COMP, 1);
        `EXPECT_RULE("R2")                                          // done after the first
        chk.reset();
        req(CHI_REQ_WRITE_EVICT_FULL, 1, CHI_ORDER_NONE, 0, 1, 0, 1);
        rsp(CHI_RSP_COMP, 1, 7);
        rsp(CHI_RSP_COMP_DBID_RESP, 1, 8);                          // a second completion
        `EXPECT_RULE("R3")
    `SVTEST_END

    // Excl for every coherent read and Dataless request, against B13.10.27
    // (a CopyBack's Excl bit is CAH: r13_copyback_comp_matrix).
    `SVTEST(r3_excl_coherent_matrix)
        int bad = 0;
        foreach (COH_READS[i]) begin
            chk.reset();
            req(COH_READS[i], 1, CHI_ORDER_NONE, 1, 1, 0, 1);
            if ((hits("R3") != 0) == spec_excl_ok(COH_READS[i])) bad++;
        end
        foreach (DATALESS[i]) begin
            chk.reset();
            req(DATALESS[i], 1, CHI_ORDER_NONE, spec_ack_required(DATALESS[i]), 1, 0, 1);
            if ((hits("R3") != 0) == spec_excl_ok(DATALESS[i])) bad++;
        end
        `FAIL_UNLESS_EQUAL(bad, 0)
    `SVTEST_END

    `SVTEST(r6_r12_copyback_data)
        req(CHI_REQ_WRITE_BACK_FULL, 1);
        rsp(CHI_RSP_COMP_DBID_RESP, 1, 7);
        dat(CHI_DAT_COPY_BACK_WRITE_DATA, 7, 0, CHI_DIR_UP, HN, RN, 0, 3'd6);
        dat(CHI_DAT_COPY_BACK_WRITE_DATA, 7, 2, CHI_DIR_UP, HN, RN, 0, 3'd2);   // Resp changed
        `EXPECT_RULE("R6")
        chk.reset();
        req(CHI_REQ_WRITE_BACK_FULL, 1);
        rsp(CHI_RSP_COMP_DBID_RESP, 1, 7);
        dat(CHI_DAT_COPY_BACK_WRITE_DATA, 7, 0, CHI_DIR_UP, HN, RN, 0, 3'd0, CHI_RESPERR_OK, 32'h1);  // _I, a byte
        `EXPECT_RULE("R12")
        chk.reset();
        req(CHI_REQ_WRITE_CLEAN_FULL, 1);
        rsp(CHI_RSP_COMP_DBID_RESP, 1, 7);
        dat(CHI_DAT_COPY_BACK_WRITE_DATA, 7, 0, CHI_DIR_UP, HN, RN, 0, 3'd6, CHI_RESPERR_OK, 32'hfffe); // Full, a byte off
        `EXPECT_RULE("R12")
        chk.reset();
        req(CHI_REQ_WRITE_BACK_FULL, 1, CHI_ORDER_NONE, 0, 1, 0, 1);
        rsp(CHI_RSP_COMP, 1, 7);
        dat(CHI_DAT_COPY_BACK_WRITE_DATA, 7, 0, CHI_DIR_UP, HN, RN, 0, 3'd6);   // data after Comp
        `EXPECT_RULE("R6")
    `SVTEST_END

    // Every (coherent request, message, RespErr), against spec_resperr_ok.
    // Excl is set (CAH on a CopyBack) so the per-message tables alone decide.
    `SVTEST(r11_resperr_coherent_matrix)
        chi_resperr_e errs[4] = '{CHI_RESPERR_OK, CHI_RESPERR_EXOK, CHI_RESPERR_DERR, CHI_RESPERR_NDERR};
        msg_e rd_msgs[3] = '{M_COMP_DATA, M_DSR, M_RSD};
        msg_e cb_msgs[3] = '{M_COMP, M_COMP_DBID, M_CBWD};
        int bad = 0, n = 0;
        foreach (COH_READS[i]) foreach (rd_msgs[j]) foreach (errs[k]) begin
            chi_resperr_e e = errs[k];
            chk.reset();
            req(COH_READS[i], 1, CHI_ORDER_NONE, 1, 1, 0, 1);
            case (rd_msgs[j])
                M_COMP_DATA: dat(CHI_DAT_COMP_DATA, 1, 0, CHI_DIR_DOWN, RN, HN, 0, 0, e);
                M_DSR:       dat(CHI_DAT_DATA_SEP_RESP, 1, 0, CHI_DIR_DOWN, RN, HN, 0, 0, e);
                default:     rsp(CHI_RSP_RESP_SEP_DATA, 1, 0, CHI_DIR_DOWN, RN, HN, 0, e);
            endcase
            n++;
            if ((hits("R11") != 0) == spec_resperr_ok(COH_READS[i], rd_msgs[j], e)) begin
                $display("R11 %s %s %s: flagged=%0d", COH_READS[i].name(), rd_msgs[j].name(), e.name(), hits("R11") != 0);
                bad++;
            end
        end
        foreach (DATALESS[i]) foreach (errs[k]) begin
            chi_resperr_e e = errs[k];
            chk.reset();
            req(DATALESS[i], 1, CHI_ORDER_NONE, spec_ack_required(DATALESS[i]), 1, 0, 1);
            rsp(CHI_RSP_COMP, 1, 0, CHI_DIR_DOWN, RN, HN, 0, e);
            n++;
            if ((hits("R11") != 0) == spec_resperr_ok(DATALESS[i], M_COMP, e)) begin
                $display("R11 %s Comp %s: flagged=%0d", DATALESS[i].name(), e.name(), hits("R11") != 0);
                bad++;
            end
        end
        foreach (COPYBACKS[i]) foreach (cb_msgs[j]) foreach (errs[k]) begin
            chi_resperr_e e = errs[k];
            chk.reset();
            req(COPYBACKS[i], 1, CHI_ORDER_NONE, 0, 1, 0, 1);
            case (cb_msgs[j])
                M_COMP:      rsp(CHI_RSP_COMP, 1, 7, CHI_DIR_DOWN, RN, HN, 0, e);
                M_COMP_DBID: rsp(CHI_RSP_COMP_DBID_RESP, 1, 7, CHI_DIR_DOWN, RN, HN, 0, e);
                default: begin
                    rsp(CHI_RSP_COMP_DBID_RESP, 1, 7);
                    dat(CHI_DAT_COPY_BACK_WRITE_DATA, 7, 0, CHI_DIR_UP, HN, RN, 0, 3'd6, e);
                end
            endcase
            n++;
            if ((hits("R11") != 0) == spec_resperr_ok(COPYBACKS[i], cb_msgs[j], e)) begin
                $display("R11 %s %s %s: flagged=%0d", COPYBACKS[i].name(), cb_msgs[j].name(), e.name(), hits("R11") != 0);
                bad++;
            end
        end
        `FAIL_UNLESS_EQUAL(n, 96)
        `FAIL_UNLESS_EQUAL(bad, 0)
    `SVTEST_END

    // Every covered snoop: SnpResp is a full answer; snoop data is permitted
    // where the oracle says (R14); RespErr per Table B9.15 (R11).
    `SVTEST(r14_snoop_matrix)
        chi_resperr_e errs[4] = '{CHI_RESPERR_OK, CHI_RESPERR_EXOK, CHI_RESPERR_DERR, CHI_RESPERR_NDERR};
        int bad = 0;
        foreach (SNOOPS[i]) begin
            bit ret0 = 0;
            chk.reset();
            snp(SNOOPS[i], 1, ret0, 1);
            snp_rsp(1, 3'd0);
            if (chk.n_errors != 0 || chk.n_open() != 0 || chk.n_unchecked != 0 || chk.n_snps_done != 1) begin
                $display("SnpResp to %s: %s", SNOOPS[i].name(), chk.last_error);
                bad++;
            end
            chk.reset();
            snp(SNOOPS[i], 1, ret0, 1);
            snp_dat(CHI_DAT_SNP_RESP_DATA, 1, 0, 3'd4);
            snp_dat(CHI_DAT_SNP_RESP_DATA, 1, 2, 3'd4);
            if ((hits("R14") != 0) == spec_snp_data_ok(SNOOPS[i])) begin
                $display("R14 data to %s: flagged=%0d", SNOOPS[i].name(), hits("R14") != 0);
                bad++;
            end
            foreach (errs[k]) for (int d = 0; d < 2; d++) begin
                if (d && !spec_snp_data_ok(SNOOPS[i])) continue;
                chk.reset();
                snp(SNOOPS[i], 1, ret0, 1);
                if (d) snp_dat(CHI_DAT_SNP_RESP_DATA, 1, 0, 3'd4, errs[k]);
                else   snp_rsp(1, 3'd0, errs[k]);
                if ((hits("R11") != 0) == spec_snp_resperr_ok(d, errs[k])) begin
                    $display("R11 %s %s %s: flagged=%0d", SNOOPS[i].name(), d ? "data" : "SnpResp",
                             errs[k].name(), hits("R11") != 0);
                    bad++;
                end
            end
        end
        `FAIL_UNLESS_EQUAL(bad, 0)
    `SVTEST_END

    `SVTEST(r14_snoop_faults)
        snp(CHI_SNP_UNIQUE, 1, 0, 0);                    // DoNotGoToSD must be 1 (B13.10.36)
        `EXPECT_RULE("R14")
        chk.reset();
        snp(CHI_SNP_CLEAN_INVALID, 1, 1, 1);             // RetToSrc must be 0 (B4.9)
        `EXPECT_RULE("R14")
        chk.reset();
        snp(CHI_SNP_SHARED, 1);
        snp_rsp(1, 3'd1);
        snp_rsp(1, 3'd1);                                // answered twice
        `EXPECT_RULE("R2")
        chk.reset();
        snp(CHI_SNP_SHARED, 1);
        snp_dat(CHI_DAT_SNP_RESP_DATA, 1, 0, 3'd5);
        snp_rsp(1, 3'd1);                                // SnpResp after data
        `EXPECT_RULE("R14")
        chk.reset();
        snp(CHI_SNP_SHARED, 1);
        snp_dat(CHI_DAT_SNP_RESP_DATA, 1, 0, 3'd5);
        snp_dat(CHI_DAT_SNP_RESP_DATA_PTL, 1, 2, 3'd5); // mixed
        `EXPECT_RULE("R14")
        chk.reset();
        snp(CHI_SNP_SHARED, 1);
        snp_dat(CHI_DAT_SNP_RESP_DATA, 1, 1, 3'd5);      // no DataID 1 on a 256-bit link
        `EXPECT_RULE("R14")
        chk.reset();
        snp(CHI_SNP_SHARED, 1);
        snp_dat(CHI_DAT_SNP_RESP_DATA, 1, 0, 3'd5);
        snp_dat(CHI_DAT_SNP_RESP_DATA, 1, 0, 3'd5);      // DataID twice
        `EXPECT_RULE("R14")
        chk.reset();
        snp(CHI_SNP_SHARED, 1);
        snp_dat(CHI_DAT_SNP_RESP_DATA, 1, 0, 3'd5);
        snp_dat(CHI_DAT_SNP_RESP_DATA, 1, 2, 3'd4);      // Resp changed
        `EXPECT_RULE("R14")
        chk.reset();
        snp(CHI_SNP_UNIQUE, 1);
        snp_dat(CHI_DAT_SNP_RESP_DATA, 1, 0, 3'd4, CHI_RESPERR_OK, 32'h7fff_ffff);   // a byte off (B2.9.3.3)
        `EXPECT_RULE("R14")
        chk.reset();
        snp(CHI_SNP_SHARED, 1);
        snp_rsp(1, 3'd1, CHI_RESPERR_NDERR);             // NDERR reports I (B9.1.3)
        `EXPECT_RULE("R14")
        chk.reset();
        snp(CHI_SNP_SHARED, 1);
        snp(CHI_SNP_UNIQUE, 1);                          // TxnID outstanding
        `EXPECT_RULE("R1")
        chk.reset();
        snp_rsp(3, 3'd0);                                // answers nothing
        `EXPECT_RULE("R2")
        chk.reset();
        snp(CHI_SNP_SHARED, 1);
        `FAIL_UNLESS(chk.check_quiescent() == 1)         // never answered
        `EXPECT_RULE("R9")
    `SVTEST_END


    // Every response and data opcode of the subsets, aimed at a transaction of
    // each class, against the oracle's class membership (R3). Responses go to
    // the requester's TxnID; data to the requester's TxnID for a read or a
    // Dataless request, and to (Home, DBID) after the DBID for a write or a
    // CopyBack.
    `SVTEST(r3_class_matrix)
        chi_req_opcode_e reps[4] = '{CHI_REQ_READ_SHARED, CHI_REQ_WRITE_NO_SNP_FULL, CHI_REQ_EVICT,
                                     CHI_REQ_WRITE_BACK_FULL};
        chi_rsp_opcode_e rsps[7] = '{CHI_RSP_READ_RECEIPT, CHI_RSP_RESP_SEP_DATA, CHI_RSP_DBID_RESP,
                                     CHI_RSP_DBID_RESP_ORD, CHI_RSP_COMP_DBID_RESP, CHI_RSP_COMP,
                                     CHI_RSP_RETRY_ACK};
        chi_dat_opcode_e dats[5] = '{CHI_DAT_COMP_DATA, CHI_DAT_DATA_SEP_RESP, CHI_DAT_NON_COPY_BACK_WRITE_DATA,
                                     CHI_DAT_WRITE_DATA_CANCEL, CHI_DAT_COPY_BACK_WRITE_DATA};
        int bad = 0;
        foreach (reps[c]) begin
            chi_req_opcode_e q = reps[c];
            foreach (rsps[i]) begin
                bit ok = spec_is_read(q)     ? spec_rsp_in_class(1, rsps[i]) :
                         spec_is_write(q)    ? spec_rsp_in_class(0, rsps[i]) :
                         spec_is_dataless(q) ? spec_dl_rsp_ok(rsps[i]) : spec_cb_rsp_ok(rsps[i]);
                chk.reset();
                req(q, 1, CHI_ORDER_NONE, spec_ack_required(q), 1, 0, spec_is_copyback(q));
                rsp(rsps[i], 1, 7);
                if ((hits("R3") != 0) == ok) begin
                    $display("R3 %s %s: flagged=%0d", q.name(), rsps[i].name(), hits("R3") != 0);
                    bad++;
                end
            end
            foreach (dats[i]) begin
                bit ok = spec_is_read(q)     ? spec_dat_in_class(1, dats[i]) :
                         spec_is_write(q)    ? spec_dat_in_class(0, dats[i]) :
                         spec_is_dataless(q) ? 1'b0 : dats[i] == CHI_DAT_COPY_BACK_WRITE_DATA;
                chk.reset();
                req(q, 1, CHI_ORDER_NONE, spec_ack_required(q));
                if (spec_is_write(q) || spec_is_copyback(q)) begin
                    rsp(spec_is_write(q) ? CHI_RSP_DBID_RESP : CHI_RSP_COMP_DBID_RESP, 1, 7);
                    dat(dats[i], 7, 0, CHI_DIR_UP, HN, RN, 0, 3'd6);
                end else
                    dat(dats[i], 1, 0);
                if ((hits("R3") != 0) == ok) begin
                    $display("R3 %s %s: flagged=%0d", q.name(), dats[i].name(), hits("R3") != 0);
                    bad++;
                end
            end
        end
        `FAIL_UNLESS_EQUAL(bad, 0)
    `SVTEST_END

    // A Dataless request and a CopyBack, retried and reissued with the credit
    // (B2.10): legal.
    `SVTEST(r8_coherent_retry)
        req(CHI_REQ_CLEAN_UNIQUE, 1, CHI_ORDER_NONE, 1);
        rsp(CHI_RSP_RETRY_ACK, 1);
        rsp(CHI_RSP_PCRD_GRANT, 0, 0, CHI_DIR_DOWN, RN, HN, 4'd0);
        req(CHI_REQ_CLEAN_UNIQUE, 1, CHI_ORDER_NONE, 1, 0, 4'd0);
        rsp(CHI_RSP_COMP, 1, 7);
        rsp(CHI_RSP_COMP_ACK, 7, 0, CHI_DIR_UP, HN, RN);
        req(CHI_REQ_WRITE_BACK_FULL, 2);
        rsp(CHI_RSP_RETRY_ACK, 2);
        rsp(CHI_RSP_PCRD_GRANT, 0, 0, CHI_DIR_DOWN, RN, HN, 4'd0);
        req(CHI_REQ_WRITE_BACK_FULL, 2, CHI_ORDER_NONE, 0, 0, 4'd0);
        rsp(CHI_RSP_COMP_DBID_RESP, 2, 8);
        dat(CHI_DAT_COPY_BACK_WRITE_DATA, 8, 0, CHI_DIR_UP, HN, RN, 0, 3'd6);
        dat(CHI_DAT_COPY_BACK_WRITE_DATA, 8, 2, CHI_DIR_UP, HN, RN, 0, 3'd6);
        if (chk.n_errors != 0) $display("unexpected: %s", chk.last_error);
        `FAIL_UNLESS_EQUAL(chk.n_errors, 0)
        `FAIL_UNLESS_EQUAL(chk.check_quiescent(), 0)
        `FAIL_UNLESS_EQUAL(chk.n_txns_done, 2)
    `SVTEST_END

    // A coherent read from a Home to an SN (B1.6: Non-snoopable only).
    `SVTEST(r3_coherent_to_subordinate)
        int bad = 0;
        foreach (COH_READS[i]) begin
            chk.reset();
            req_hs(COH_READS[i], 1);
            if ((hits("R3") != 0) == spec_to_sn_ok(COH_READS[i])) begin
                $display("R3 to SN %s: flagged=%0d", COH_READS[i].name(), hits("R3") != 0);
                bad++;
            end
        end
        `FAIL_UNLESS_EQUAL(bad, 0)
    `SVTEST_END

    // CopyBackWriteData other than _I with a byte disabled, for every
    // CopyBack, against spec_full (B2.9.3.1).
    `SVTEST(r12_copyback_be_matrix)
        int bad = 0;
        foreach (COPYBACKS[i]) begin
            chk.reset();
            req(COPYBACKS[i], 1);
            rsp(CHI_RSP_COMP_DBID_RESP, 1, 7);
            dat(CHI_DAT_COPY_BACK_WRITE_DATA, 7, 0, CHI_DIR_UP, HN, RN, 0, 3'd6, CHI_RESPERR_OK, 32'hfffe);
            if ((hits("R12") != 0) != spec_full(COPYBACKS[i])) begin
                $display("R12 BE %s: flagged=%0d", COPYBACKS[i].name(), hits("R12") != 0);
                bad++;
            end
        end
        `FAIL_UNLESS_EQUAL(bad, 0)
    `SVTEST_END

    // A forwarding response answers only a forwarding snoop (B4.3): to a
    // covered snoop it is R14; SnpRespDataPtl RespErr per Table B9.15.
    `SVTEST(r14_snoop_fwded_and_ptl)
        chi_resperr_e errs[4] = '{CHI_RESPERR_OK, CHI_RESPERR_EXOK, CHI_RESPERR_DERR, CHI_RESPERR_NDERR};
        chi_msg m;
        int bad = 0;
        foreach (SNOOPS[i]) for (int d = 0; d < 2; d++) begin
            chk.reset();
            snp(SNOOPS[i], 1);
            if (d) snp_dat(CHI_DAT_SNP_RESP_DATA_FWDED, 1, 0, 3'd1);
            else begin
                m = new("rn", CHI_DIR_UP, CHI_CH_RSP);
                m.rsp = '0; m.rsp.tgt_id = HN; m.rsp.src_id = RN; m.rsp.txn_id = 1;
                m.rsp.opcode = CHI_RSP_SNP_RESP_FWDED;
                chk.observe(m);
            end
            if (hits("R14") == 0 || chk.n_unchecked != 0) begin
                $display("Fwded %s to %s: R14=%0d unchecked=%0d", d ? "data" : "rsp", SNOOPS[i].name(),
                         hits("R14"), chk.n_unchecked);
                bad++;
            end
        end
        foreach (SNOOPS[i]) foreach (errs[k]) begin
            if (!spec_snp_data_ok(SNOOPS[i])) continue;
            chk.reset();
            snp(SNOOPS[i], 1);
            snp_dat(CHI_DAT_SNP_RESP_DATA_PTL, 1, 0, 3'd4, errs[k], 32'h00ff);
            if ((hits("R11") != 0) == spec_snp_resperr_ok(1, errs[k])) begin
                $display("R11 %s Ptl %s: flagged=%0d", SNOOPS[i].name(), errs[k].name(), hits("R11") != 0);
                bad++;
            end
        end
        `FAIL_UNLESS_EQUAL(bad, 0)
    `SVTEST_END

    `SVUNIT_TESTS_END
endmodule
