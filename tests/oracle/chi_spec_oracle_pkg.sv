// The spec's flow rules for the implemented subset, transcribed a second
// time: written from IHI0050H independently of tables/chi_flows.yaml, so a
// wrong cell in either shows up as a disagreement. Used by the checker-teeth
// matrices (tests/unit) and the transaction-level proofs (tests/formal_tl).
// 2-state, in fw-hdl's static subset.
package chi_spec_oracle_pkg;
    import chi_types_pkg::*;

    function automatic bit spec_is_read(chi_req_opcode_e op);
        return op == CHI_REQ_READ_NO_SNP || op == CHI_REQ_READ_ONCE;
    endfunction

    function automatic bit spec_is_write(chi_req_opcode_e op);
        return op == CHI_REQ_WRITE_NO_SNP_FULL || op == CHI_REQ_WRITE_NO_SNP_PTL ||
               op == CHI_REQ_WRITE_UNIQUE_FULL || op == CHI_REQ_WRITE_UNIQUE_PTL;
    endfunction

    function automatic bit is_wns(chi_req_opcode_e op);
        return op == CHI_REQ_WRITE_NO_SNP_FULL || op == CHI_REQ_WRITE_NO_SNP_PTL;
    endfunction

    // B2.3.1.2 Figure B2.2, B2.3.2.1 Figure B2.3, B2.10: the messages a read
    // or a write of the subset may carry (the spec's, so NCBWrDataCompAck
    // too, which the tables leave out).
    function automatic bit spec_rsp_in_class(bit read, chi_rsp_opcode_e op);
        if (op == CHI_RSP_RETRY_ACK || op == CHI_RSP_COMP_ACK) return 1'b1;
        if (read) return op == CHI_RSP_READ_RECEIPT || op == CHI_RSP_RESP_SEP_DATA;
        return op == CHI_RSP_DBID_RESP || op == CHI_RSP_DBID_RESP_ORD ||
               op == CHI_RSP_COMP_DBID_RESP || op == CHI_RSP_COMP;
    endfunction
    function automatic bit spec_dat_in_class(bit read, chi_dat_opcode_e op);
        if (read) return op == CHI_DAT_COMP_DATA || op == CHI_DAT_DATA_SEP_RESP;
        return op == CHI_DAT_NON_COPY_BACK_WRITE_DATA || op == CHI_DAT_WRITE_DATA_CANCEL ||
               op == CHI_DAT_NON_COPY_BACK_WRITE_DATA_COMP_ACK;
    endfunction

    // Table B2.9: Order, RN-to-HN or HN-to-SN; B2.7.5.1: all six may order.
    function automatic bit spec_order_ok(chi_order_e o, bit from_home);
        return from_home || o != CHI_ORDER_REQ_ACCEPTED;
    endfunction

    // Tables B9.2, B9.3 (reads), B9.7, B9.8 (writes). EXOK is the exclusive
    // result, so only ReadNoSnp and WriteNoSnp results carry it; RespSepData
    // carries no data error; write data carries no NDERR.
    typedef enum {M_COMP_DATA, M_DSR, M_RSD, M_COMP, M_COMP_DBID, M_NCB, M_WDC} msg_e;
    function automatic bit spec_resperr_ok(chi_req_opcode_e op, msg_e m, chi_resperr_e e);
        case (m)
            M_COMP_DATA:         return e != CHI_RESPERR_EXOK || op == CHI_REQ_READ_NO_SNP;
            M_DSR:               return e != CHI_RESPERR_EXOK;
            M_RSD:               return e == CHI_RESPERR_OK || e == CHI_RESPERR_NDERR;
            M_COMP, M_COMP_DBID: return e != CHI_RESPERR_EXOK || is_wns(op);
            default:             return e == CHI_RESPERR_OK || e == CHI_RESPERR_DERR;
        endcase
    endfunction

    // B13.10 WriteDataCancel: a requester may cancel a Ptl write, a Home only
    // a WriteNoSnp. B2.9.3.1: a Full write enables every byte.
    function automatic bit spec_cancel_ok(chi_req_opcode_e op, bit from_home);
        return from_home ? is_wns(op)
                         : (op == CHI_REQ_WRITE_NO_SNP_PTL || op == CHI_REQ_WRITE_UNIQUE_PTL);
    endfunction
    function automatic bit spec_full(chi_req_opcode_e op);
        return op == CHI_REQ_WRITE_NO_SNP_FULL || op == CHI_REQ_WRITE_UNIQUE_FULL;
    endfunction

    // Table B2.6, B2.3.1.2: DMT and separate responses are out for an ordered
    // read without CompAck. B2.3.2.1: DWT (alternative 1) has no CompAck.
    function automatic bit spec_dmt_sep_ok(chi_order_e o, bit ack);
        return o == CHI_ORDER_NONE || ack;
    endfunction
    // B6.3.1: an Exclusive ReadNoSnp does not use separate responses.
    function automatic bit spec_excl_sep_ok(bit excl);
        return !excl;
    endfunction
    function automatic bit spec_dwt_ok(bit ack);
        return !ack;
    endfunction

    // B1.6 (SN-F, SN-I), C3.2: a Subordinate processes Non-snoopable requests.
    function automatic bit spec_to_sn_ok(chi_req_opcode_e op);
        return op == CHI_REQ_READ_NO_SNP || is_wns(op);
    endfunction

    // B13.10.27: of the subset, ReadNoSnp and WriteNoSnp may be Exclusive.
    function automatic bit spec_excl_ok(chi_req_opcode_e op);
        return op == CHI_REQ_READ_NO_SNP || is_wns(op);
    endfunction
endpackage
