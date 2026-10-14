// Transaction-level proofs of the snoop automaton (design §9 F4; K.05).
//
// chi_flow_fsm_pkg's chi_fs_* functions are what chi_flow_check checks about
// one snoop (R14). These SVUnit tests feed them one snoop and up to K = 4
// answers, all free, and check what they ACCEPT against chi_spec_oracle_pkg
// and against facts the test observes from the raw messages. K = 4 is the
// longest answer: SnpRespData in four packets on a 128-bit link.
//
// Run dynamically (random samples) and, through fw-hdl's formal SVUnit flow
// (`dfm run fv-tl`), proven for every snoop and every answer sequence.
`include "svunit_defines.svh"

`ifndef FW_SAMPLES
`define FW_SAMPLES 256
`endif

module chi_flow_snp_unit_test;
    import svunit_pkg::svunit_testcase;
    import chi_types_pkg::*;
    import chi_flow_fsm_pkg::*;
    import chi_spec_oracle_pkg::*;

    string name = "chi_flow_snp_ut";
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

    // The line bytes a packet with this DataID carries (B2.9.4).
    function automatic bit [63:0] cov_of(bit [1:0] id, bit [3:0] ids_expected);
        if (ids_expected == 4'b1111) return 64'hffff << (16 * id);
        if (ids_expected == 4'b0101) return 64'hffff_ffff << (16 * id);
        return '1;
    endfunction

    // What the test sees of the answers, independently of the automaton.
    typedef struct packed {
        bit rsp;            // a SnpResp
        bit dat, ptl;       // SnpRespData, SnpRespDataPtl packets
        bit [3:0] ids;      // DataIDs delivered
        bit twice;          // a DataID delivered twice
        bit resperr_bad;    // a RespErr the oracle forbids
        bit nderr_not_i;    // NDERR with a state other than I (B9.1.3)
        bit be_not_full;    // SnpRespData with a byte not enabled (B2.9.3.3)
        bit resp_differs;   // two packets with different Resp
        bit [2:0] resp;
        bit any;
    } obs_t;

    function automatic obs_t observe(obs_t o, chi_ff_msg_t m);
        if (m.is_dat) begin
            if (m.dat_op == CHI_DAT_SNP_RESP_DATA_PTL) o.ptl = 1;
            else                                      o.dat = 1;
            if (o.ids[m.data_id]) o.twice = 1;
            o.ids[m.data_id] = 1'b1;
            if (m.dat_op == CHI_DAT_SNP_RESP_DATA && |(m.cov & ~m.be)) o.be_not_full = 1;
            if (!spec_snp_resperr_ok(1'b1, m.resp_err)) o.resperr_bad = 1;
        end else begin
            o.rsp = 1;
            if (!spec_snp_resperr_ok(1'b0, m.resp_err)) o.resperr_bad = 1;
            if (m.resp_err == CHI_RESPERR_NDERR && m.resp != 3'd0) o.nderr_not_i = 1;
        end
        if (o.any && m.resp != o.resp) o.resp_differs = 1;
        o.resp = m.resp;
        o.any  = 1;
        return o;
    endfunction

    // A covered snoop; the answers are snoop-response opcodes (the checker
    // routes nothing else to a snoop).
    `define FS_SNP(q) \
        `FAIL_UNLESS(std::randomize(q) with { \
            q.opcode inside {CHI_SNP_ONCE, CHI_SNP_CLEAN, CHI_SNP_SHARED, CHI_SNP_UNIQUE, \
                             CHI_SNP_CLEAN_SHARED, CHI_SNP_CLEAN_INVALID, CHI_SNP_MAKE_INVALID}; \
            q.ids_expected inside {4'b1111, 4'b0101, 4'b0001}; })

    `define FS_MSG(m) \
        `FAIL_UNLESS(std::randomize(m) with { \
            s.done -> m == '0; \
            !s.done -> (m.is_dat ? m.dat_op inside {CHI_DAT_SNP_RESP_DATA, CHI_DAT_SNP_RESP_DATA_PTL} \
                                 : m.rsp_op == CHI_RSP_SNP_RESP); }) \
        m.cov = cov_of(m.data_id, q.ids_expected); \
        if (!s.done) begin \
            o = observe(o, m); \
            s = chi_fs_step(s, m); \
            if (s.why != '0) clean = 0; \
        end

    `define FS_RUN \
        `FS_SNP(q) \
        s = chi_fs_start(q); \
        clean = (s.why == '0); \
        o = '0; \
        `FS_MSG(m0) `FS_MSG(m1) `FS_MSG(m2) `FS_MSG(m3)

    `define FS_VARS \
        chi_fs_snp_t q; \
        chi_ff_msg_t m0, m1, m2, m3; \
        chi_fs_state_t s; \
        obs_t o; \
        bit clean;

    `SVUNIT_TESTS_BEGIN

    // The snoop's fields are ones a Home may send (B4.9, B13.10.36).
    `SVTEST(accepted_snoop_fields)
        `FS_VARS
        repeat (`FW_SAMPLES) begin
            `FS_RUN
            `FAIL_IF(clean && !spec_snp_fields_ok(q.opcode, q.ret_to_src, q.dngsd))
        end
    `SVTEST_END

    // A completed answer is one SnpResp, or data for every DataID of the
    // line of one kind, each once (B4.3, B4.5.2, B2.9.4).
    `SVTEST(accepted_answer_is_whole)
        `FS_VARS
        repeat (`FW_SAMPLES) begin
            `FS_RUN
            `FAIL_IF(clean && s.done && o.rsp && (o.dat || o.ptl))
            `FAIL_IF(clean && s.done && !o.rsp && o.ids != q.ids_expected)
            `FAIL_IF(clean && (o.dat && o.ptl))
            `FAIL_IF(clean && o.twice)
            `FAIL_IF(clean && o.resp_differs)
        end
    `SVTEST_END

    // Data only for a snoop that may return it (Table B4.49, Table B9.15).
    `SVTEST(accepted_data_is_permitted)
        `FS_VARS
        repeat (`FW_SAMPLES) begin
            `FS_RUN
            `FAIL_IF(clean && (o.dat || o.ptl) && !spec_snp_data_ok(q.opcode))
        end
    `SVTEST_END

    // RespErr per Table B9.15; an NDERR reports I (B9.1.3); SnpRespData
    // enables every byte (B2.9.3.3).
    `SVTEST(accepted_packet_rules)
        `FS_VARS
        repeat (`FW_SAMPLES) begin
            `FS_RUN
            `FAIL_IF(clean && o.resperr_bad)
            `FAIL_IF(clean && o.nderr_not_i)
            `FAIL_IF(clean && o.be_not_full)
        end
    `SVTEST_END

    // The bound is enough: four accepted answers end every snoop.
    `SVTEST(four_messages_end_every_clean_run)
        `FS_VARS
        repeat (`FW_SAMPLES) begin
            `FS_RUN
            `FAIL_IF(clean && !s.done)
        end
    `SVTEST_END

    // ---- covers (formal only; see chi_flow_fsm_unit_test.sv) -------------------
`ifdef FW_FORMAL
    `define FS_COVER(name, cond) \
        `SVTEST(cover_snp_``name) \
            `FS_VARS \
            repeat (`FW_SAMPLES) begin \
                `FS_RUN \
                `FAIL_IF(cond) \
            end \
        `SVTEST_END

    `FS_COVER(resp,           clean && s.done && o.rsp)
    `FS_COVER(resp_nderr,     clean && s.done && o.rsp && s.why == '0 && m0.resp_err == CHI_RESPERR_NDERR)
    `FS_COVER(data_128b,      clean && s.done && o.dat && q.ids_expected == 4'b1111)
    `FS_COVER(data_ptl,       clean && s.done && o.ptl)
    `FS_COVER(data_derr,      clean && s.done && o.dat && m0.resp_err == CHI_RESPERR_DERR)
    `FS_COVER(once_no_sd,     clean && s.done && q.opcode == CHI_SNP_ONCE && !q.dngsd && q.ret_to_src)
    `FS_COVER(unique,         clean && s.done && q.opcode == CHI_SNP_UNIQUE && o.dat)
    `FS_COVER(make_invalid,   clean && s.done && q.opcode == CHI_SNP_MAKE_INVALID)
    `FS_COVER(clean_invalid,  clean && s.done && q.opcode == CHI_SNP_CLEAN_INVALID && o.ptl)
`endif

    `SVUNIT_TESTS_END
endmodule
