// The test Home's choices (chi_test_home), as pure functions (design §9 F4).
//
// chi_test_home serves one request in three steps: the policy draws its
// choices (chi_home_policy), chi_hp_plan() turns the draw into what the Home
// does with this request, and the Home's tasks carry the plan out, taking
// every field value of what they send from the functions below. Kept pure
// and 2-state, like chi_flow_fsm_pkg, so tests/formal_tl proves that every
// plan, for every request, draw and Subordinate answer, gives the requester a
// flow the automaton accepts and the Subordinate a request it accepts.
//
// The order in which the tasks send what the plan says, and the PCrdGrant
// after a RetryAck, stay in the class; chi_flow_check checks them in every
// simulation.
package chi_home_plan_pkg;
    import chi_types_pkg::*;
    import chi_flow_tables_pkg::*;

    // The policy's draw for one request (chi_home_policy's rand bits).
    typedef struct packed {
        bit retry;          // answer RetryAck (only if AllowRetry)
        bit dmt;            // read data straight from the SN
        bit sep;            // RespSepData + DataSepResp
        bit comb;           // CompDBIDResp
        bit dwt;            // write data straight to the SN
    } chi_hp_draw_t;

    // What the Home does with one request.
    typedef struct packed {
        bit              retry;     // RetryAck, and nothing else
        bit              read;      // else a write
        bit              receipt;   // ReadReceipt to the requester
        bit              local_err; // answered by the Home with its own error, not the SN
        bit              dmt;
        bit              sep;
        bit              dwt;
        bit              comb;
        chi_req_opcode_e sn_op;     // the request to the SN (none if local_err)
        chi_order_e      sn_order;
    } chi_hp_plan_t;

    function automatic bit chi_hp_is_read(chi_req_opcode_e op);
        return op inside {CHI_REQ_READ_NO_SNP, CHI_REQ_READ_ONCE};
    endfunction

    // A choice the flow tables forbid for the request is never taken; nor DMT
    // or DWT once the Home has found an error (B9.1.3). The Home has no
    // exclusive monitor (the SN has, B6.3.4), so an Exclusive's result is the
    // SN's: no separate responses for an Exclusive read, nor DMT, which the
    // Home cannot know will fail (B6.3.1); no CompDBIDResp for an Exclusive
    // write, which would answer before the SN.
    function automatic chi_hp_plan_t chi_hp_plan(chi_req_opcode_e op, chi_order_e order,
                                                 bit exp_comp_ack, bit excl, bit allow_retry,
                                                 chi_resperr_e fault, chi_hp_draw_t d);
        chi_hp_plan_t p = '0;
        p.read  = chi_hp_is_read(op);
        p.retry = allow_retry && d.retry;
        if (p.retry) return p;
        p.local_err = (fault != CHI_RESPERR_OK);
        if (p.read) begin
            p.receipt  = (order != CHI_ORDER_NONE);
            p.dmt      = d.dmt && chi_ft_dmt_ok(order, exp_comp_ack) && !p.local_err && !excl;
            p.sep      = d.sep && chi_ft_sep_ok(order, exp_comp_ack) && !excl;
            p.sn_op    = CHI_REQ_READ_NO_SNP;
            // With DMT the SN's ReadReceipt tells the Home it will not be
            // retried (Table B2.6).
            p.sn_order = p.dmt ? CHI_ORDER_REQ_ACCEPTED : CHI_ORDER_NONE;
        end else begin
            p.dwt      = d.dwt && chi_ft_dwt_ok(order, exp_comp_ack) && !p.local_err;
            p.comb     = d.comb && !p.dwt && !excl;
            p.sn_op    = (op inside {CHI_REQ_WRITE_NO_SNP_FULL, CHI_REQ_WRITE_UNIQUE_FULL})
                         ? CHI_REQ_WRITE_NO_SNP_FULL : CHI_REQ_WRITE_NO_SNP_PTL;
            p.sn_order = CHI_ORDER_NONE;
        end
        return p;
    endfunction

    // ---- what the Home sends the requester --------------------------------------
    // Each function takes the whole plan and reads the fields that concern it.
    /* verilator lint_off UNUSEDSIGNAL */
    // Read data: DataSepResp with separate responses, else CompData.
    function automatic chi_dat_opcode_e chi_hp_rd_dat_op(chi_hp_plan_t p);
        return p.sep ? CHI_DAT_DATA_SEP_RESP : CHI_DAT_COMP_DATA;
    endfunction

    // A read data packet's RespErr: the Home's own error, or the SN's.
    function automatic chi_resperr_e chi_hp_rd_dat_err(chi_hp_plan_t p, chi_resperr_e fault,
                                                       chi_resperr_e sn_err);
        return p.local_err ? fault : sn_err;
    endfunction

    // RespSepData's RespErr: NDERR if the Home already knows the data is
    // bad, else OK (an SN error then arrives in the data, B9.1.4.1).
    function automatic chi_resperr_e chi_hp_rsd_err(chi_resperr_e fault);
        return (fault == CHI_RESPERR_NDERR) ? CHI_RESPERR_NDERR : CHI_RESPERR_OK;
    endfunction

    // The write's DBID response; a CompDBIDResp carries the Home's own error.
    function automatic chi_rsp_opcode_e chi_hp_wr_dbid_op(chi_hp_plan_t p);
        return p.comb ? CHI_RSP_COMP_DBID_RESP : CHI_RSP_DBID_RESP;
    endfunction

    function automatic chi_resperr_e chi_hp_wr_dbid_err(chi_hp_plan_t p, chi_resperr_e fault);
        return p.comb ? fault : CHI_RESPERR_OK;
    endfunction

    // The write's Comp (not sent with CompDBIDResp): with DWT the SN's
    // Comp's; else the Home's own error, or the worst the SN reported.
    function automatic chi_resperr_e chi_hp_wr_comp_err(chi_hp_plan_t p, chi_resperr_e fault,
                                                        bit sn_comb, chi_resperr_e sn_dbid_err,
                                                        chi_resperr_e sn_comp_err);
        if (p.dwt)       return sn_comp_err;
        if (p.local_err) return fault;
        if (sn_comb)     return sn_dbid_err;
        return chi_resperr_worst(sn_dbid_err, sn_comp_err);
    endfunction
    /* verilator lint_on UNUSEDSIGNAL */
endpackage
