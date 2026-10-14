// L2 suite (design §7.2, l2_rn_sn): RN-I adapter <-> test Home <-> SN adapter
// <-> memory. Transactions go in through chi_xact_if only; data is checked
// against a byte-level reference. The Home picks a legal flow shape per
// request (DMT or not, separate or combined responses, retry), so the same
// tests exercise every shape. Runs in `tlm` and `xtor`.
//
// The flow checker classifies every completed transaction into a flow shape
// from the generated tables (chi_flow_tables_pkg); flow_shapes_all_seen
// requires every shape the Home can produce.
`include "svunit_defines.svh"

module l2_rn_sn_unit_test;
    import svunit_pkg::svunit_testcase;
    import chi_types_pkg::*;
    import fw_proto_chi_pkg::*;
    import chi_test_pkg::*;
    import chi_flow_tables_pkg::*;

    string name = "l2_rn_sn_ut";
    svunit_testcase svunit_ut;
    chi_l2_env env;

    // Reference: what each line should hold.
    logic [511:0] ref_line[chi_addr_t];

    function void build();
        svunit_ut = new(name);
    endfunction

    task setup();
        svunit_ut.setup();
        chi_env_base::wait_ready();
        $cast(env, chi_env_base::inst);
        defaults();
    endtask

    // The randomized defaults every test starts from.
    function void defaults();
        env.home.pol.retry_pct = 0;
        env.home.pol.comb_pct  = 50;
        env.home.pol.dwt_pct   = 33;
        env.home.clear_errors();
        env.sn.randomize_policy = 1;
        env.mem.faults.delete();
    endfunction

    // Every test ends quiescent: the flow checker has seen every transaction
    // complete legally (after the pin monitors have caught up).
    task teardown();
        #(1ns);
        void'(env.chk.check_quiescent());
        if (env.chk.n_errors != 0) $display("flow checker: %s", env.chk.last_error);
        `FAIL_UNLESS_EQUAL(env.n_errors(), 0)
        `FAIL_UNLESS(env.chk.n_txns_done > 0)
        defaults();
        env.clear();
        svunit_ut.teardown();
    endtask

    function automatic chi_addr_t line_of(chi_addr_t a);
        return {a[CHI_ADDR_W_MAX-1:6], 6'b0};
    endfunction

    function automatic logic [511:0] expect_line(chi_addr_t a);
        chi_addr_t la = line_of(a);
        return ref_line.exists(la) ? ref_line[la] : chi_mem_model::init_line(la);
    endfunction

    // A random address in a small region, so tests revisit lines.
    function automatic chi_addr_t rand_addr();
        chi_addr_t a = '0;
        a[13:0] = 14'($urandom);
        return a;
    endfunction

    // A write, and its effect on the reference: none if it is cancelled or
    // answered NDERR (nothing was written), else the enabled bytes.
    task automatic write(chi_req_opcode_e op, chi_addr_t addr, chi_size_t size,
                         logic [511:0] data, logic [63:0] be, output chi_xact_rsp_t rsp,
                         input bit exp_comp_ack = 0, input bit cancel = 0,
                         input logic [7:0] poison = '0, input chi_order_e order = CHI_ORDER_NONE);
        chi_xact_req_t r = chi_xact_req_init();
        logic [511:0] l;
        r.opcode = op; r.addr = addr; r.size = size; r.data = data;
        r.be     = chi_is_full_write(op) ? chi_window_be(addr, size) : (be & chi_window_be(addr, size));
        r.exp_comp_ack = exp_comp_ack;
        r.cancel = cancel;
        r.poison = poison;
        r.order  = order;
        env.rn.xact.xact(rsp, r);
        if (cancel || rsp.resp_err == CHI_RESPERR_NDERR) return;
        l = expect_line(addr);
        for (int i = 0; i < 64; i++) if (r.be[i]) l[8*i +: 8] = data[8*i +: 8];
        ref_line[line_of(addr)] = l;
    endtask

    // Read and check the window against the reference. Returns mismatching bytes.
    task automatic read_check(chi_req_opcode_e op, chi_addr_t addr, chi_size_t size,
                              chi_order_e order, bit exp_comp_ack, output int bad,
                              output chi_xact_rsp_t rsp);
        chi_xact_req_t r = chi_xact_req_init();
        logic [511:0] e = expect_line(addr);
        logic [63:0]  w = chi_window_be(addr, size);
        r.opcode = op; r.addr = addr; r.size = size; r.order = order; r.exp_comp_ack = exp_comp_ack;
        env.rn.xact.xact(rsp, r);
        bad = 0;
        for (int i = 0; i < 64; i++)
            if (w[i] && rsp.data[8*i +: 8] !== e[8*i +: 8]) begin
                if (bad < 4) $display("  byte %0d: got %02h want %02h", i, rsp.data[8*i +: 8], e[8*i +: 8]);
                bad++;
            end
        if (bad != 0) $display("read %s @%0h size %0d: %0d bytes wrong", op.name(), addr, size, bad);
    endtask

    function automatic logic [511:0] rand_line();
        logic [511:0] l;
        for (int i = 0; i < 16; i++) l[32*i +: 32] = $urandom;
        return l;
    endfunction

    `SVUNIT_TESTS_BEGIN

    // Full-line writes, then reads of the same lines.
    `SVTEST(write_read_full_lines)
        chi_xact_rsp_t rsp;
        chi_addr_t a[$];
        int bad, total = 0;
        for (int i = 0; i < 16; i++) a.push_back(line_of(rand_addr()));
        foreach (a[i]) write(CHI_REQ_WRITE_NO_SNP_FULL, a[i], 3'd6, rand_line(), '1, rsp);
        foreach (a[i]) begin
            read_check(CHI_REQ_READ_NO_SNP, a[i], 3'd6, CHI_ORDER_NONE, 0, bad, rsp);
            total += bad;
            `FAIL_UNLESS_EQUAL(rsp.resp_err, CHI_RESPERR_OK)
        end
        `FAIL_UNLESS_EQUAL(total, 0)
    `SVTEST_END

    // Partial writes of every size, random byte enables, WriteNoSnpPtl and
    // WriteUniquePtl; full-line reads see exactly the enabled bytes changed.
    `SVTEST(partial_writes)
        chi_xact_rsp_t rsp;
        int bad, total = 0;
        for (int i = 0; i < 32; i++) begin
            chi_addr_t a = rand_addr();
            chi_size_t s = chi_size_t'($urandom_range(6));
            logic [63:0] be = {$urandom, $urandom};
            write((i % 2) ? CHI_REQ_WRITE_UNIQUE_PTL : CHI_REQ_WRITE_NO_SNP_PTL,
                  a, s, rand_line(), be, rsp);
            read_check(CHI_REQ_READ_NO_SNP, line_of(a), 3'd6, CHI_ORDER_NONE, 0, bad, rsp);
            total += bad;
        end
        `FAIL_UNLESS_EQUAL(total, 0)
    `SVTEST_END

    // Reads of every Size at random offsets: the right packets (DataID) and
    // the right bytes inside the window.
    `SVTEST(read_every_size)
        chi_xact_rsp_t rsp;
        int bad, total = 0;
        for (int s = 0; s <= 6; s++)
            for (int i = 0; i < 6; i++) begin
                read_check((i % 2) ? CHI_REQ_READ_ONCE : CHI_REQ_READ_NO_SNP,
                           rand_addr(), chi_size_t'(s), CHI_ORDER_NONE, 0, bad, rsp);
                total += bad;
            end
        `FAIL_UNLESS_EQUAL(total, 0)
    `SVTEST_END

    // Ordered reads (ReadReceipt), Request and Endpoint Order, with and
    // without CompAck. (Order = ReqAccepted is reserved from an RN, Table
    // B2.9; only the Home uses it, towards the SN.)
    `SVTEST(ordered_reads)
        chi_xact_rsp_t rsp;
        int bad, total = 0;
        for (int i = 0; i < 16; i++) begin
            read_check((i % 4 < 2) ? CHI_REQ_READ_NO_SNP : CHI_REQ_READ_ONCE,
                       rand_addr(), chi_size_t'($urandom_range(6)),
                       (i % 3 == 0) ? CHI_ORDER_ENDPOINT : CHI_ORDER_REQ, i % 2, bad, rsp);
            total += bad;
        end
        `FAIL_UNLESS_EQUAL(total, 0)
    `SVTEST_END

    // Many transactions in flight at once, each to its own line.
    // Every write request with each RN-to-HN Order (B2.7.5.1 permits it on
    // all of them), checked by reading back.
    `SVTEST(ordered_writes)
        chi_xact_rsp_t rsp;
        int bad, total = 0;
        chi_req_opcode_e ops[4] = '{CHI_REQ_WRITE_NO_SNP_FULL, CHI_REQ_WRITE_NO_SNP_PTL,
                                    CHI_REQ_WRITE_UNIQUE_FULL, CHI_REQ_WRITE_UNIQUE_PTL};
        for (int i = 0; i < 16; i++) begin
            chi_addr_t a = rand_addr();
            write(ops[i % 4], a, chi_size_t'($urandom_range(6)), rand_line(), {$urandom, $urandom}, rsp,
                  i % 3 == 0, 0, '0, (i % 8 < 4) ? CHI_ORDER_REQ : CHI_ORDER_ENDPOINT);
            read_check(CHI_REQ_READ_NO_SNP, line_of(a), 3'd6, CHI_ORDER_NONE, 0, bad, rsp);
            total += bad;
        end
        `FAIL_UNLESS_EQUAL(total, 0)
    `SVTEST_END

    `SVTEST(concurrent_transactions)
        chi_addr_t a[$];
        logic [511:0] d[$];
        int bad_total = 0;
        for (int i = 0; i < 32; i++) begin
            a.push_back({38'd0, 8'(i), 6'b0} + 52'h10000);
            d.push_back(rand_line());
        end
        foreach (a[i]) fork
            automatic int k = i;
            begin
                chi_xact_rsp_t rsp;
                int bad;
                write(CHI_REQ_WRITE_NO_SNP_FULL, a[k], 3'd6, d[k], '1, rsp);
                read_check(CHI_REQ_READ_NO_SNP, a[k], 3'd6, CHI_ORDER_NONE, 0, bad, rsp);
                bad_total += bad;
            end
        join_none
        wait fork;
        `FAIL_UNLESS_EQUAL(bad_total, 0)
    `SVTEST_END

    // Half of all requests are retried; PCrdGrant sometimes overtakes the
    // RetryAck (B2.10). Every transaction still completes, correctly.
    `SVTEST(retry_storm)
        chi_xact_rsp_t rsp;
        int bad, total = 0, retries = 0;
        env.home.pol.retry_pct = 50;
        for (int i = 0; i < 32; i++) begin
            chi_addr_t a = rand_addr();
            if (i % 2) begin
                write(CHI_REQ_WRITE_NO_SNP_FULL, line_of(a), 3'd6, rand_line(), '1, rsp);
            end else begin
                read_check(CHI_REQ_READ_ONCE, a, chi_size_t'($urandom_range(6)),
                           CHI_ORDER_NONE, 0, bad, rsp);
                total += bad;
            end
            retries += rsp.n_retries;
        end
        `FAIL_UNLESS_EQUAL(total, 0)
        `FAIL_UNLESS(retries > 0)
        `FAIL_UNLESS_EQUAL(retries, env.home.n_retries)
    `SVTEST_END

    // Retries with many transactions in flight: several retried requests
    // wait for P-credits of one type at once, and each PCrdGrant serves
    // exactly one of them (B2.10) -- never two, which the flow checker would
    // flag as AllowRetry=0 without a credit (R8) and, at the end, as unused
    // credits (R9).
    `SVTEST(retry_concurrent)
        int bad_total = 0, retries = 0;
        int unsigned home_retries0 = env.home.n_retries;
        env.home.pol.retry_pct = 50;
        for (int i = 0; i < 32; i++) fork
            automatic int k = i;
            begin
                chi_xact_rsp_t rsp;
                int bad;
                chi_addr_t a = {38'd0, 8'(k), 6'b0} + 52'h20000;
                write(CHI_REQ_WRITE_NO_SNP_FULL, a, 3'd6, rand_line(), '1, rsp);
                retries += rsp.n_retries;
                read_check(CHI_REQ_READ_ONCE, a, 3'd6, CHI_ORDER_NONE, 0, bad, rsp);
                retries += rsp.n_retries;
                bad_total += bad;
            end
        join_none
        wait fork;
        `FAIL_UNLESS_EQUAL(bad_total, 0)
        `FAIL_UNLESS(retries > 1)
        `FAIL_UNLESS_EQUAL(retries, env.home.n_retries - home_retries0)
    `SVTEST_END

    // Every flow shape the Home can produce (the goal in the generated
    // tables) is seen and classified by the flow checker, and the messages
    // that are not part of a shape -- RetryAck with its PCrdGrant,
    // ReadReceipt, CompAck -- show up on the link (monitor path).
    `SVTEST(flow_shapes_all_seen)
        chi_xact_rsp_t rsp;
        int bad;
        int n_retry = 0, n_pcrd = 0, n_rr = 0, n_ack = 0;
        string missing[$], unexpected[$];
        env.home.pol.retry_pct = 25;
        env.mon.clear();
        for (int i = 0; i < 64; i++) begin
            chi_addr_t a = rand_addr();
            case (i % 4)
                0: write(CHI_REQ_WRITE_NO_SNP_FULL, line_of(a), 3'd6, rand_line(), '1, rsp);
                1: read_check(CHI_REQ_READ_NO_SNP, a, 3'd6, CHI_ORDER_NONE, 0, bad, rsp);
                2: read_check(CHI_REQ_READ_ONCE, a, 3'd6, CHI_ORDER_REQ, 1, bad, rsp);
                3: write(CHI_REQ_WRITE_UNIQUE_PTL, a, chi_size_t'($urandom_range(6)), rand_line(),
                         {$urandom, $urandom}, rsp, i % 8 == 3);
            endcase
        end
        #(1ns);
        foreach (env.mon.msgs[i]) begin
            chi_msg m = env.mon.msgs[i];
            if (m.link == "rn" && m.ch == CHI_CH_RSP) case (m.rsp.opcode)
                CHI_RSP_RETRY_ACK:      n_retry++;
                CHI_RSP_PCRD_GRANT:     n_pcrd++;
                CHI_RSP_READ_RECEIPT:   n_rr++;
                CHI_RSP_COMP_ACK:       n_ack++;
                default: ;
            endcase
        end
        env.chk.shapes_missing(missing);
        begin
            chi_ft_shape_e s = s.first();
            string line = "shapes:";
            for (int k = 0; k < CHI_FT_N_SHAPES; k++) begin
                line = {line, $sformatf(" %s=%0d", s.name(), env.chk.shape_hits[s])};
                s = s.next();
            end
            $display("%s retried=%0d retry=%0d pcrd=%0d receipt=%0d compack=%0d",
                     line, env.chk.n_retried, n_retry, n_pcrd, n_rr, n_ack);
        end
        env.chk.shapes_unexpected(unexpected);
        foreach (missing[k]) $display("shape never seen: %s", missing[k]);
        foreach (unexpected[k]) $display("shape seen but not a goal: %s", unexpected[k]);
        `FAIL_UNLESS_EQUAL(missing.size(), 0)
        `FAIL_UNLESS_EQUAL(unexpected.size(), 0)
        `FAIL_UNLESS(n_retry > 0 && n_pcrd == n_retry)
        `FAIL_UNLESS(env.chk.n_retried > 0)
        `FAIL_UNLESS(n_rr > 0)
        `FAIL_UNLESS(n_ack > 0)
    `SVTEST_END

    // DWT (B2.3.2.1 alt 1): every write the Home may send DWT goes that way;
    // the data reaches memory all the same.
    `SVTEST(dwt_writes)
        chi_xact_rsp_t rsp;
        int bad, total = 0;
        chi_req_opcode_e ops[4] = '{CHI_REQ_WRITE_NO_SNP_FULL, CHI_REQ_WRITE_NO_SNP_PTL,
                                   CHI_REQ_WRITE_UNIQUE_FULL, CHI_REQ_WRITE_UNIQUE_PTL};
        env.home.pol.dwt_pct = 100;
        for (int i = 0; i < 24; i++) begin
            chi_addr_t a = rand_addr();
            chi_size_t sz = chi_size_t'($urandom_range(6));
            write(ops[i % 4], a, sz, rand_line(), {$urandom, $urandom}, rsp);
            read_check(CHI_REQ_READ_NO_SNP, line_of(a), 3'd6, CHI_ORDER_NONE, 0, bad, rsp);
            total += bad;
        end
        #(1ns);
        `FAIL_UNLESS_EQUAL(total, 0)
        `FAIL_UNLESS_EQUAL(env.chk.shape_hits[CHI_FT_WR_DWT], 24)
    `SVTEST_END

    // Writes with ExpCompAck: the RN sends CompAck after its data, and the
    // Home never uses DWT for them (the DWT flow has no CompAck).
    `SVTEST(write_comp_ack)
        chi_xact_rsp_t rsp;
        int bad, total = 0, n_ack = 0;
        env.home.pol.dwt_pct = 100;
        env.mon.clear();
        for (int i = 0; i < 16; i++) begin
            chi_addr_t a = rand_addr();
            write((i % 2) ? CHI_REQ_WRITE_UNIQUE_FULL : CHI_REQ_WRITE_UNIQUE_PTL,
                  a, chi_size_t'($urandom_range(6)), rand_line(), {$urandom, $urandom}, rsp, 1);
            read_check(CHI_REQ_READ_NO_SNP, line_of(a), 3'd6, CHI_ORDER_NONE, 0, bad, rsp);
            total += bad;
        end
        #(1ns);
        foreach (env.mon.msgs[i])
            if (env.mon.msgs[i].link == "rn" && env.mon.msgs[i].ch == CHI_CH_RSP &&
                env.mon.msgs[i].rsp.opcode == CHI_RSP_COMP_ACK) n_ack++;
        `FAIL_UNLESS_EQUAL(total, 0)
        `FAIL_UNLESS_EQUAL(n_ack, 16)
        `FAIL_UNLESS_EQUAL(env.chk.shape_hits[CHI_FT_WR_DWT], 0)
    `SVTEST_END

    // WriteDataCancel (B13.10): a cancelled partial write completes and
    // changes nothing, whichever shape the Home picks (DWT included: the
    // cancel then goes from the RN straight to the SN).
    `SVTEST(write_data_cancel)
        chi_xact_rsp_t rsp;
        int bad, total = 0, n_cancel = 0;
        env.mon.clear();
        for (int i = 0; i < 24; i++) begin
            chi_addr_t a = rand_addr();
            write((i % 2) ? CHI_REQ_WRITE_NO_SNP_PTL : CHI_REQ_WRITE_UNIQUE_PTL,
                  a, chi_size_t'($urandom_range(6)), rand_line(), '1, rsp, 0, 1);
            `FAIL_UNLESS_EQUAL(rsp.resp_err, CHI_RESPERR_OK)
            read_check(CHI_REQ_READ_NO_SNP, line_of(a), 3'd6, CHI_ORDER_NONE, 0, bad, rsp);
            total += bad;
        end
        #(1ns);
        foreach (env.mon.msgs[i])
            if (env.mon.msgs[i].ch == CHI_CH_DAT && env.mon.msgs[i].dat.opcode == CHI_DAT_WRITE_DATA_CANCEL)
                n_cancel++;
        `FAIL_UNLESS_EQUAL(total, 0)
        `FAIL_UNLESS(n_cancel >= 24)
    `SVTEST_END

    // Errors from the target (B9): DERR and NDERR on reads in every shape,
    // and on writes reported in the Comp. DERR data is still delivered; an
    // NDERR write changes nothing.
    `SVTEST(errors_from_the_sn)
        chi_xact_rsp_t rsp;
        int bad, total = 0;
        chi_addr_t a_derr  = 52'h2000, a_nderr = 52'h2040;
        // Separate write responses everywhere, so the Comp carries the error.
        env.home.pol.comb_pct = 0;
        env.sn.randomize_policy = 0;
        env.sn.pol.comb_write_rsp = 0;
        env.sn.pol.delay = 0;
        write(CHI_REQ_WRITE_NO_SNP_FULL, a_derr, 3'd6, rand_line(), '1, rsp);
        env.mem.set_error(a_derr,  CHI_RESPERR_DERR);
        env.mem.set_error(a_nderr, CHI_RESPERR_NDERR);
        for (int i = 0; i < 12; i++) begin
            read_check((i % 2) ? CHI_REQ_READ_ONCE : CHI_REQ_READ_NO_SNP, a_derr + 16 * (i % 4),
                       chi_size_t'(i % 7), (i % 3 == 0) ? CHI_ORDER_REQ : CHI_ORDER_NONE, i % 2, bad, rsp);
            `FAIL_UNLESS_EQUAL(rsp.resp_err, CHI_RESPERR_DERR)
            total += bad;                                   // DERR: the data is still right
            read_check(CHI_REQ_READ_NO_SNP, a_nderr, chi_size_t'(i % 7), CHI_ORDER_NONE, 0, bad, rsp);
            `FAIL_UNLESS_EQUAL(rsp.resp_err, CHI_RESPERR_NDERR)
        end
        for (int i = 0; i < 8; i++) begin
            write((i % 2) ? CHI_REQ_WRITE_UNIQUE_PTL : CHI_REQ_WRITE_NO_SNP_FULL, a_derr, 3'd6,
                  rand_line(), {$urandom, $urandom}, rsp);
            `FAIL_UNLESS_EQUAL(rsp.resp_err, CHI_RESPERR_DERR)
            write(CHI_REQ_WRITE_NO_SNP_FULL, a_nderr, 3'd6, rand_line(), '1, rsp);
            `FAIL_UNLESS_EQUAL(rsp.resp_err, CHI_RESPERR_NDERR)
        end
        env.mem.faults.delete();
        read_check(CHI_REQ_READ_NO_SNP, a_derr, 3'd6, CHI_ORDER_NONE, 0, bad, rsp);
        total += bad;
        read_check(CHI_REQ_READ_NO_SNP, a_nderr, 3'd6, CHI_ORDER_NONE, 0, bad, rsp);
        total += bad;                                       // the NDERR writes did nothing
        `FAIL_UNLESS_EQUAL(total, 0)
    `SVTEST_END

    // The Home's own NDERR (B9.1.1): answered without the SN, never by DMT
    // (B9.1.3), the right number of packets, NDERR in every one.
    `SVTEST(errors_from_the_home)
        chi_xact_rsp_t rsp;
        int bad, total = 0;
        int unsigned dmt0, sn_reads0;
        chi_addr_t a = 52'h3000;
        env.home.set_error(a, CHI_RESPERR_NDERR);
        dmt0      = env.chk.shape_hits[CHI_FT_RD_DMT_COMPDATA];
        sn_reads0 = env.mem.n_reads;
        for (int i = 0; i < 16; i++) begin
            read_check((i % 2) ? CHI_REQ_READ_ONCE : CHI_REQ_READ_NO_SNP, a, chi_size_t'(i % 7),
                       (i % 4 == 1) ? CHI_ORDER_REQ : CHI_ORDER_NONE, i % 3 == 0, bad, rsp);
            `FAIL_UNLESS_EQUAL(rsp.resp_err, CHI_RESPERR_NDERR)
            write(CHI_REQ_WRITE_NO_SNP_PTL, a, chi_size_t'(i % 7), rand_line(), '1, rsp);
            `FAIL_UNLESS_EQUAL(rsp.resp_err, CHI_RESPERR_NDERR)
        end
        #(1ns);
        `FAIL_UNLESS_EQUAL(env.chk.shape_hits[CHI_FT_RD_DMT_COMPDATA], dmt0)
        `FAIL_UNLESS_EQUAL(env.mem.n_reads, sn_reads0)
        env.home.clear_errors();
        read_check(CHI_REQ_READ_NO_SNP, a, 3'd6, CHI_ORDER_NONE, 0, bad, rsp);
        `FAIL_UNLESS_EQUAL(bad, 0)                           // nothing was written
    `SVTEST_END

    // Poison (B9.2.1) is stored with the data and returned with it, per
    // 8-byte chunk; a write of a whole chunk cleans it.
    `SVTEST(poison_round_trip)
        chi_xact_rsp_t rsp;
        int bad;
        for (int i = 0; i < 8; i++) begin
            chi_addr_t   a  = line_of(rand_addr()) + 52'h8000;
            logic [7:0]  pz = 8'($urandom) | 8'h01;
            write(CHI_REQ_WRITE_NO_SNP_FULL, a, 3'd6, rand_line(), '1, rsp, 0, 0, pz);
            read_check(CHI_REQ_READ_NO_SNP, a, 3'd6, CHI_ORDER_NONE, 0, bad, rsp);
            `FAIL_UNLESS_EQUAL(bad, 0)
            `FAIL_UNLESS_EQUAL(rsp.poison, pz)
            // clean chunk 0 with an 8-byte write
            write(CHI_REQ_WRITE_NO_SNP_PTL, a, 3'd3, rand_line(), '1, rsp);
            read_check(CHI_REQ_READ_ONCE, a, 3'd6, CHI_ORDER_NONE, 0, bad, rsp);
            `FAIL_UNLESS_EQUAL(bad, 0)
            `FAIL_UNLESS_EQUAL(rsp.poison, pz & 8'hfe)
        end
    `SVTEST_END

    // L3: fw_mem_if over CHI. 64-bit writes with byte strobes, then reads,
    // against the same reference (design §5.5).
    `SVTEST(fw_mem_if_access)
        int bad = 0;
        for (int i = 0; i < 32; i++) begin
            logic [51:0] a = {38'd0, 14'($urandom)} & ~52'h7;
            logic [63:0] d = {$urandom, $urandom}, got;
            logic [7:0]  st = 8'($urandom);
            logic [511:0] l = expect_line(chi_addr_t'(a));
            bit err;
            env.to_mem.mem.write(err, a, d, st);
            `FAIL_IF(err)
            for (int b = 0; b < 8; b++) if (st[b]) l[8*(a[5:0] + b) +: 8] = d[8*b +: 8];
            ref_line[line_of(chi_addr_t'(a))] = l;
            env.to_mem.mem.read(got, err, a);
            `FAIL_IF(err)
            if (got !== l[8*a[5:0] +: 64]) begin
                bad++;
                $display("mem_if @%0h: got %016h want %016h", a, got, l[8*a[5:0] +: 64]);
            end
        end
        `FAIL_UNLESS_EQUAL(bad, 0)
    `SVTEST_END

    `SVUNIT_TESTS_END
endmodule
