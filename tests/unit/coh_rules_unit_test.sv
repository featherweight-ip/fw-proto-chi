// Coherence rules (K.06): spot checks of chi_coh_rules_pkg against IHI0050H,
// written from the spec tables directly (not from tables/chi_coh_rules.yaml),
// so a wrong row in the yaml shows up here. Each check names its table. Two
// B4.9 rules are checked over every state, as properties the tables must
// agree with.
`include "svunit_defines.svh"

module coh_rules_unit_test;
    import svunit_pkg::svunit_testcase;
    import chi_types_pkg::*;
    import chi_coh_rules_pkg::*;

    string name = "coh_rules_ut";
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

    localparam chi_snp_opcode_e FIRST_CUT_SNOOPS[7] = '{CHI_SNP_ONCE, CHI_SNP_CLEAN, CHI_SNP_SHARED,
        CHI_SNP_UNIQUE, CHI_SNP_CLEAN_SHARED, CHI_SNP_CLEAN_INVALID, CHI_SNP_MAKE_INVALID};

    `SVUNIT_TESTS_BEGIN

    // Tables B4.38, B4.43, B4.44: issue states.
    `SVTEST(issue_states)
        `FAIL_UNLESS(chi_coh_req_ok(CHI_REQ_READ_SHARED, CHI_CS_I))
        `FAIL_IF(chi_coh_req_ok(CHI_REQ_READ_SHARED, CHI_CS_SC))
        `FAIL_UNLESS(chi_coh_req_ok(CHI_REQ_READ_UNIQUE, CHI_CS_UD))          // permitted
        `FAIL_IF(chi_coh_req_expected(CHI_REQ_READ_UNIQUE, CHI_CS_UD))        // not expected
        `FAIL_UNLESS(chi_coh_req_expected(CHI_REQ_READ_UNIQUE, CHI_CS_SC))
        `FAIL_UNLESS(chi_coh_req_ok(CHI_REQ_CLEAN_UNIQUE, CHI_CS_SD))
        `FAIL_IF(chi_coh_req_ok(CHI_REQ_MAKE_UNIQUE, CHI_CS_UD))
        `FAIL_IF(chi_coh_req_ok(CHI_REQ_EVICT, CHI_CS_SC))                    // B4.7.2 note: I first
        `FAIL_UNLESS(chi_coh_req_ok(CHI_REQ_WRITE_EVICT_FULL, CHI_CS_UC))
        `FAIL_IF(chi_coh_req_ok(CHI_REQ_WRITE_BACK_FULL, CHI_CS_UC))
        `FAIL_UNLESS(chi_coh_req_ok(CHI_REQ_WRITE_BACK_FULL, CHI_CS_SD))
        `FAIL_IF(chi_coh_req_known(CHI_REQ_READ_NOT_SHARED_DIRTY))            // outside the first cut
    `SVTEST_END

    // Table B4.38: read completions.
    `SVTEST(read_completions)
        `FAIL_UNLESS(chi_coh_cmp_ok(CHI_REQ_READ_SHARED, CHI_CS_I, CHI_CK_COMP_DATA, 3'b111, CHI_CS_SD))
        `FAIL_IF(chi_coh_cmp_ok(CHI_REQ_READ_SHARED, CHI_CS_I, CHI_CK_DATA_SEP_RESP, 3'b111, CHI_CS_SD))
        `FAIL_UNLESS(chi_coh_cmp_ok(CHI_REQ_READ_SHARED, CHI_CS_I, CHI_CK_COMP_DATA, 3'b001, CHI_CS_SC))
        `FAIL_IF(chi_coh_cmp_ok(CHI_REQ_READ_SHARED, CHI_CS_I, CHI_CK_COMP_DATA, 3'b001, CHI_CS_UC))
        `FAIL_UNLESS(chi_coh_cmp_ok(CHI_REQ_READ_SHARED, CHI_CS_UCE, CHI_CK_DATA_SEP_RESP, 3'b110, CHI_CS_UD))
        `FAIL_UNLESS(chi_coh_cmp_ok(CHI_REQ_READ_UNIQUE, CHI_CS_SC, CHI_CK_COMP_DATA, 3'b010, CHI_CS_UC))
        `FAIL_IF(chi_coh_cmp_ok(CHI_REQ_READ_UNIQUE, CHI_CS_SD, CHI_CK_COMP_DATA, 3'b010, CHI_CS_UC))
        `FAIL_UNLESS(chi_coh_cmp_ok(CHI_REQ_READ_UNIQUE, CHI_CS_SD, CHI_CK_COMP_DATA, 3'b010, CHI_CS_UD))
        `FAIL_UNLESS(chi_coh_cmp_ok(CHI_REQ_READ_CLEAN, CHI_CS_UCE, CHI_CK_COMP_DATA, 3'b001, CHI_CS_UC))
        `FAIL_IF(chi_coh_cmp_ok(CHI_REQ_READ_ONCE, CHI_CS_I, CHI_CK_COMP_DATA, 3'b001, CHI_CS_I))
        `FAIL_UNLESS(chi_coh_cmp_ok(CHI_REQ_READ_ONCE, CHI_CS_I, CHI_CK_COMP_DATA, 3'b000, CHI_CS_I))
        `FAIL_IF(chi_coh_cmp_ok(CHI_REQ_READ_ONCE, CHI_CS_I, CHI_CK_COMP_DATA, 3'b010, CHI_CS_UC))
    `SVTEST_END

    // Table B4.43: dataless completions.
    `SVTEST(dataless_completions)
        `FAIL_UNLESS(chi_coh_cmp_ok(CHI_REQ_CLEAN_UNIQUE, CHI_CS_I, CHI_CK_COMP, 3'b010, CHI_CS_UCE))
        `FAIL_UNLESS(chi_coh_cmp_ok(CHI_REQ_CLEAN_UNIQUE, CHI_CS_SC, CHI_CK_COMP, 3'b010, CHI_CS_UC))
        `FAIL_IF(chi_coh_cmp_ok(CHI_REQ_CLEAN_UNIQUE, CHI_CS_SC, CHI_CK_COMP, 3'b010, CHI_CS_UD))
        `FAIL_UNLESS(chi_coh_cmp_ok(CHI_REQ_CLEAN_UNIQUE, CHI_CS_SD, CHI_CK_COMP, 3'b010, CHI_CS_UD))
        `FAIL_UNLESS(chi_coh_cmp_ok(CHI_REQ_MAKE_UNIQUE, CHI_CS_SC, CHI_CK_COMP, 3'b010, CHI_CS_UD))
        `FAIL_UNLESS(chi_coh_cmp_ok(CHI_REQ_CLEAN_SHARED, CHI_CS_UC, CHI_CK_COMP, 3'b001, CHI_CS_UC))
        `FAIL_IF(chi_coh_cmp_ok(CHI_REQ_CLEAN_SHARED, CHI_CS_UC, CHI_CK_COMP, 3'b001, CHI_CS_SC))
        `FAIL_UNLESS(chi_coh_cmp_ok(CHI_REQ_EVICT, CHI_CS_I, CHI_CK_COMP, 3'b000, CHI_CS_I))
        `FAIL_IF(chi_coh_cmp_ok(CHI_REQ_EVICT, CHI_CS_I, CHI_CK_COMP_DATA, 3'b000, CHI_CS_I))
    `SVTEST_END

    // Table B4.44 and B4.11.1: CopyBack data and CompAck.
    `SVTEST(copybacks)
        `FAIL_UNLESS(chi_coh_cb_ok(CHI_REQ_WRITE_BACK_FULL, CHI_CS_UD, CHI_CK_CB_DATA, 3'b110, CHI_CS_I))
        `FAIL_IF(chi_coh_cb_ok(CHI_REQ_WRITE_BACK_FULL, CHI_CS_UD, CHI_CK_CB_DATA, 3'b010, CHI_CS_I))
        `FAIL_UNLESS(chi_coh_cb_ok(CHI_REQ_WRITE_BACK_FULL, CHI_CS_UC, CHI_CK_CB_DATA, 3'b000, CHI_CS_I))   // B4.11.1
        `FAIL_IF(chi_coh_cb_ok(CHI_REQ_WRITE_BACK_FULL, CHI_CS_UD, CHI_CK_CB_DATA, 3'b000, CHI_CS_I))      // dirty: data
        `FAIL_UNLESS(chi_coh_cb_ok(CHI_REQ_WRITE_BACK_FULL, CHI_CS_SD, CHI_CK_COMP_ACK, 3'b111, CHI_CS_I))
        `FAIL_UNLESS(chi_coh_cb_ok(CHI_REQ_WRITE_CLEAN_FULL, CHI_CS_UD, CHI_CK_CB_DATA, 3'b110, CHI_CS_UC))
        `FAIL_IF(chi_coh_cb_ok(CHI_REQ_WRITE_CLEAN_FULL, CHI_CS_UD, CHI_CK_CB_DATA, 3'b110, CHI_CS_I))
        `FAIL_UNLESS(chi_coh_cb_ok(CHI_REQ_WRITE_EVICT_FULL, CHI_CS_I, CHI_CK_CB_DATA, 3'b000, CHI_CS_I))
        `FAIL_IF(chi_coh_cb_ok(CHI_REQ_WRITE_EVICT_FULL, CHI_CS_UC, CHI_CK_CB_DATA, 3'b110, CHI_CS_I))
    `SVTEST_END

    // Tables B4.46-B4.49 and B4.10: snoop responses.
    `SVTEST(snoop_responses)
        `FAIL_UNLESS(chi_coh_snp_ok(CHI_SNP_SHARED, CHI_CS_UD, 0, 0, CHI_CK_SNP_RESP_DATA, 3'b011, CHI_CS_SD))
        `FAIL_IF(chi_coh_snp_ok(CHI_SNP_SHARED, CHI_CS_UD, 0, 1, CHI_CK_SNP_RESP_DATA, 3'b011, CHI_CS_SD))    // DoNotGoToSD
        `FAIL_UNLESS(chi_coh_snp_ok(CHI_SNP_SHARED, CHI_CS_UD, 0, 1, CHI_CK_SNP_RESP_DATA, 3'b101, CHI_CS_SC))
        `FAIL_UNLESS(chi_coh_snp_ok(CHI_SNP_UNIQUE, CHI_CS_SC, 0, 0, CHI_CK_SNP_RESP, 3'b000, CHI_CS_I))
        `FAIL_IF(chi_coh_snp_ok(CHI_SNP_UNIQUE, CHI_CS_SC, 1, 0, CHI_CK_SNP_RESP, 3'b000, CHI_CS_I))
        `FAIL_UNLESS(chi_coh_snp_ok(CHI_SNP_UNIQUE, CHI_CS_SC, 1, 0, CHI_CK_SNP_RESP_DATA, 3'b000, CHI_CS_I))
        `FAIL_IF(chi_coh_snp_ok(CHI_SNP_UNIQUE, CHI_CS_UC, 0, 0, CHI_CK_SNP_RESP, 3'b000, CHI_CS_SC))
        `FAIL_IF(chi_coh_snp_ok(CHI_SNP_CLEAN_INVALID, CHI_CS_UC, 1, 0, CHI_CK_SNP_RESP, 3'b000, CHI_CS_I))  // RetToSrc must be 0
        `FAIL_UNLESS(chi_coh_snp_ok(CHI_SNP_MAKE_INVALID, CHI_CS_UD, 0, 0, CHI_CK_SNP_RESP, 3'b000, CHI_CS_I))
        `FAIL_UNLESS(chi_coh_snp_ok(CHI_SNP_ONCE, CHI_CS_UC, 0, 0, CHI_CK_SNP_RESP, 3'b010, CHI_CS_SC))     // permitted final
        `FAIL_UNLESS(chi_coh_snp_ok(CHI_SNP_ONCE, CHI_CS_UD, 0, 0, CHI_CK_SNP_RESP_DATA, 3'b010, CHI_CS_UD))
        `FAIL_UNLESS(chi_coh_snp_ok(CHI_SNP_CLEAN_SHARED, CHI_CS_UD, 0, 0, CHI_CK_SNP_RESP_DATA, 3'b110, CHI_CS_UC))
        `FAIL_UNLESS(chi_coh_snp_ok(CHI_SNP_CLEAN, CHI_CS_SC, 1, 0, CHI_CK_SNP_RESP, 3'b001, CHI_CS_SC))
        `FAIL_UNLESS(chi_coh_snp_ok(CHI_SNP_CLEAN, CHI_CS_UDP, 1, 0, CHI_CK_SNP_RESP_DATA_PTL, 3'b100, CHI_CS_I))
        `FAIL_IF(chi_coh_snp_known(CHI_SNP_SHARED_FWD))                                                       // P4
    `SVTEST_END

    // B4.9 and B13.10.36: the snoop fields a Home sets.
    `SVTEST(snoop_fields)
        `FAIL_UNLESS(chi_coh_snp_fields_ok(CHI_SNP_SHARED, 1, 0))
        `FAIL_IF(chi_coh_snp_fields_ok(CHI_SNP_UNIQUE, 0, 0))                // DoNotGoToSD must be 1
        `FAIL_UNLESS(chi_coh_snp_fields_ok(CHI_SNP_UNIQUE, 1, 1))
        `FAIL_IF(chi_coh_snp_fields_ok(CHI_SNP_CLEAN_INVALID, 1, 1))         // RetToSrc must be 0
        `FAIL_UNLESS(chi_coh_snp_fields_ok(CHI_SNP_MAKE_INVALID, 0, 1))
        `FAIL_UNLESS(chi_coh_snp_fields_ok(CHI_SNP_ONCE, 0, 0))
    `SVTEST_END

    // B4.4.2 Table B4.26 and its substitutions: the snoops a Home may send.
    `SVTEST(home_snoops)
        `FAIL_UNLESS(chi_coh_home_snp_ok(CHI_REQ_READ_SHARED, CHI_SNP_SHARED))     // SnpSharedFwd, non-fwd
        `FAIL_UNLESS(chi_coh_home_snp_ok(CHI_REQ_READ_SHARED, CHI_SNP_CLEAN))
        `FAIL_IF(chi_coh_home_snp_ok(CHI_REQ_READ_SHARED, CHI_SNP_UNIQUE))
        `FAIL_UNLESS(chi_coh_home_snp_ok(CHI_REQ_READ_UNIQUE, CHI_SNP_CLEAN_INVALID)) // invalidating -> CleanInvalid
        `FAIL_IF(chi_coh_home_snp_ok(CHI_REQ_READ_UNIQUE, CHI_SNP_MAKE_INVALID))   // would lose dirty data
        `FAIL_UNLESS(chi_coh_home_snp_ok(CHI_REQ_MAKE_UNIQUE, CHI_SNP_MAKE_INVALID))
        `FAIL_IF(chi_coh_home_snp_ok(CHI_REQ_CLEAN_UNIQUE, CHI_SNP_MAKE_INVALID))
        `FAIL_UNLESS(chi_coh_home_snp_ok(CHI_REQ_READ_ONCE, CHI_SNP_CLEAN_SHARED))  // any non-invalidating
        `FAIL_IF(chi_coh_home_snp_ok(CHI_REQ_READ_ONCE, CHI_SNP_CLEAN_INVALID))
        `FAIL_UNLESS(chi_coh_home_snp_ok(CHI_REQ_WRITE_UNIQUE_PTL, CHI_SNP_UNIQUE))
        `FAIL_IF(chi_coh_home_snp_ok(CHI_REQ_WRITE_UNIQUE_PTL, CHI_SNP_MAKE_INVALID)) // partial: keep dirty data
        for (int o = 0; o < 32; o++) begin
            `FAIL_IF(chi_coh_home_snp_ok(CHI_REQ_EVICT, chi_snp_opcode_e'(o)))
            `FAIL_IF(chi_coh_home_snp_ok(CHI_REQ_WRITE_BACK_FULL, chi_snp_opcode_e'(o)))
        end
        `FAIL_UNLESS(chi_coh_home_binv_ok(CHI_SNP_CLEAN_INVALID))
        `FAIL_IF(chi_coh_home_binv_ok(CHI_SNP_MAKE_INVALID))
        `FAIL_UNLESS(chi_coh_snp_invalidating(CHI_SNP_UNIQUE))
        `FAIL_IF(chi_coh_snp_invalidating(CHI_SNP_CLEAN_SHARED))
    `SVTEST_END

    // B4.6 Tables B4.36, B4.37: silent transitions.
    `SVTEST(silent_transitions)
        `FAIL_UNLESS(chi_coh_silent_ok(CHI_SILENT_STORE_PARTIAL, CHI_CS_UC, CHI_CS_UD))
        `FAIL_UNLESS(chi_coh_silent_ok(CHI_SILENT_STORE_PARTIAL, CHI_CS_UCE, CHI_CS_UDP))
        `FAIL_IF(chi_coh_silent_ok(CHI_SILENT_STORE_PARTIAL, CHI_CS_SC, CHI_CS_UD))     // a store needs Unique
        `FAIL_UNLESS(chi_coh_silent_ok(CHI_SILENT_EVICT, CHI_CS_SC, CHI_CS_I))
        `FAIL_IF(chi_coh_silent_ok(CHI_SILENT_EVICT, CHI_CS_UD, CHI_CS_I))              // dirty: write back
        `FAIL_UNLESS(chi_coh_silent_ok(CHI_SILENT_SHARE, CHI_CS_UC, CHI_CS_SC))
        for (int a = 0; a < 5; a++)
            `FAIL_IF(chi_coh_silent_ok(chi_coh_silent_e'(a), CHI_CS_UC, CHI_CS_UCE))   // never (B4.6)
    `SVTEST_END

    // B4.9 over every state: a Dirty line answers every first-cut snoop but
    // SnpMakeInvalid with data; a Shared Clean line answers with no data when
    // RetToSrc is 0.
    `SVTEST(b4_9_properties)
        int bad = 0;
        foreach (FIRST_CUT_SNOOPS[i]) begin
            chi_snp_opcode_e op = FIRST_CUT_SNOOPS[i];
            for (int s = 0; s < 7; s++) for (int r = 0; r < 8; r++) for (int f = 0; f < 7; f++)
                for (int ret = 0; ret < 2; ret++) begin
                    chi_cstate_e st = chi_cstate_e'(s), fin = chi_cstate_e'(f);
                    bit dirty = st inside {CHI_CS_UD, CHI_CS_SD, CHI_CS_UDP};
                    if (dirty && op != CHI_SNP_MAKE_INVALID &&
                        chi_coh_snp_ok(op, st, ret[0], 0, CHI_CK_SNP_RESP, 3'(r), fin)) begin
                        $display("dirty without data: %s %s -> %s resp=%0d ret=%0d", op.name(), st.name(), fin.name(), r, ret);
                        bad++;
                    end
                    if (st == CHI_CS_SC && ret == 0 &&
                        chi_coh_snp_ok(op, st, 0, 0, CHI_CK_SNP_RESP_DATA, 3'(r), fin)) begin
                        $display("SC with data, RetToSrc=0: %s -> %s resp=%0d", op.name(), fin.name(), r);
                        bad++;
                    end
                end
        end
        `FAIL_UNLESS_EQUAL(bad, 0)
    `SVTEST_END

    `SVUNIT_TESTS_END
endmodule
