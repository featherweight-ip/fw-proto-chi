// The spec's flow rules for the implemented subset, transcribed a second
// time: written from IHI0050H independently of tables/chi_flows.yaml, so a
// wrong cell in either shows up as a disagreement. Used by the checker-teeth
// matrices (tests/unit) and the transaction-level proofs (tests/formal_tl).
// 2-state, in fw-hdl's static subset.
package chi_spec_oracle_pkg;
    import chi_types_pkg::*;

    // The coherent subset (K.05): B2.3.1.1 Allocating Reads, B2.3.5 Dataless,
    // B2.3.2.3 CopyBack.
    function automatic bit spec_is_coh_read(chi_req_opcode_e op);
        return op == CHI_REQ_READ_CLEAN || op == CHI_REQ_READ_SHARED || op == CHI_REQ_READ_UNIQUE;
    endfunction

    function automatic bit spec_is_read(chi_req_opcode_e op);
        return op == CHI_REQ_READ_NO_SNP || op == CHI_REQ_READ_ONCE || spec_is_coh_read(op);
    endfunction
    function automatic bit spec_is_dataless(chi_req_opcode_e op);
        return op == CHI_REQ_CLEAN_UNIQUE || op == CHI_REQ_MAKE_UNIQUE || op == CHI_REQ_EVICT ||
               op == CHI_REQ_CLEAN_SHARED || op == CHI_REQ_CLEAN_INVALID || op == CHI_REQ_MAKE_INVALID;
    endfunction
    function automatic bit spec_is_copyback(chi_req_opcode_e op);
        return op == CHI_REQ_WRITE_BACK_FULL || op == CHI_REQ_WRITE_CLEAN_FULL ||
               op == CHI_REQ_WRITE_EVICT_FULL;
    endfunction

    // Table B2.8, RN-F column: Y (must) and N (must not) use CompAck.
    function automatic bit spec_ack_required(chi_req_opcode_e op);
        return spec_is_coh_read(op) || op == CHI_REQ_CLEAN_UNIQUE || op == CHI_REQ_MAKE_UNIQUE;
    endfunction
    function automatic bit spec_ack_forbidden(chi_req_opcode_e op);
        return spec_is_dataless(op) && !spec_ack_required(op);
    endfunction

    // Table B2.13: a Home answers a CopyBack with Comp only when CAH = 1
    // (every CopyBack of the subset; WriteEvictOrEvict is not in it).
    function automatic bit spec_cb_comp_ok(chi_req_opcode_e op, bit cah);
        return !spec_is_copyback(op) || cah;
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

    // B2.3.5 Figure B2.11 (alternatives 1, 2), B2.3.2.3 Figure B2.5, B2.10:
    // the messages a Dataless request or a CopyBack of the subset may carry.
    function automatic bit spec_dl_rsp_ok(chi_rsp_opcode_e op);
        return op == CHI_RSP_COMP || op == CHI_RSP_COMP_ACK || op == CHI_RSP_RETRY_ACK;
    endfunction
    function automatic bit spec_cb_rsp_ok(chi_rsp_opcode_e op);
        return spec_dl_rsp_ok(op) || op == CHI_RSP_COMP_DBID_RESP;
    endfunction

    // Table B2.9: Order, RN-to-HN or HN-to-SN; B2.7.5.1: all six may order.
    function automatic bit spec_order_ok(chi_order_e o, bit from_home);
        return from_home || o != CHI_ORDER_REQ_ACCEPTED;
    endfunction

    // Tables B9.2, B9.3 (reads), B9.5 (Dataless), B9.7, B9.8 (writes). EXOK
    // is the exclusive result, so only the results of requests that may be
    // Exclusive carry it (B6.3.1: ReadNoSnp, ReadClean, ReadShared,
    // CleanUnique, WriteNoSnp); RespSepData carries no data error; write and
    // CopyBack data carry no NDERR; Evict's Comp and a CopyBack's Comp carry
    // no DERR (no data was involved).
    typedef enum {M_COMP_DATA, M_DSR, M_RSD, M_COMP, M_COMP_DBID, M_NCB, M_WDC, M_CBWD} msg_e;
    function automatic bit spec_resperr_ok(chi_req_opcode_e op, msg_e m, chi_resperr_e e);
        case (m)
            M_COMP_DATA:         return e != CHI_RESPERR_EXOK || op == CHI_REQ_READ_NO_SNP ||
                                        op == CHI_REQ_READ_CLEAN || op == CHI_REQ_READ_SHARED;
            M_DSR:               return e != CHI_RESPERR_EXOK;
            M_RSD:               return e == CHI_RESPERR_OK || e == CHI_RESPERR_NDERR;
            M_COMP: begin
                if (op == CHI_REQ_EVICT || spec_is_copyback(op))
                    return e == CHI_RESPERR_OK || e == CHI_RESPERR_NDERR;
                return e != CHI_RESPERR_EXOK || is_wns(op) || op == CHI_REQ_CLEAN_UNIQUE;
            end
            M_COMP_DBID:         return e != CHI_RESPERR_EXOK || is_wns(op);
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
        return op == CHI_REQ_WRITE_NO_SNP_FULL || op == CHI_REQ_WRITE_UNIQUE_FULL || spec_is_copyback(op);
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

    // B13.10.27: of the subset, ReadNoSnp, WriteNoSnp, ReadClean, ReadShared
    // and CleanUnique may be Exclusive.
    function automatic bit spec_excl_ok(chi_req_opcode_e op);
        return op == CHI_REQ_READ_NO_SNP || is_wns(op) || op == CHI_REQ_READ_CLEAN ||
               op == CHI_REQ_READ_SHARED || op == CHI_REQ_CLEAN_UNIQUE;
    endfunction

    // ---- snoops (K.05) -------------------------------------------------------------
    // B4.3: the non-forwarding snoops of the first cut. Every one may be
    // answered by SnpResp; all but SnpMakeInvalid by SnpRespData or
    // SnpRespDataPtl (Table B4.49: SnpMakeInvalid never returns data).
    function automatic bit spec_snp_known(chi_snp_opcode_e op);
        return op == CHI_SNP_ONCE || op == CHI_SNP_CLEAN || op == CHI_SNP_SHARED ||
               op == CHI_SNP_UNIQUE || op == CHI_SNP_CLEAN_SHARED || op == CHI_SNP_CLEAN_INVALID ||
               op == CHI_SNP_MAKE_INVALID;
    endfunction
    function automatic bit spec_snp_data_ok(chi_snp_opcode_e op);
        return spec_snp_known(op) && op != CHI_SNP_MAKE_INVALID;
    endfunction
    // B4.9: RetToSrc is 0 in SnpCleanShared, SnpCleanInvalid and
    // SnpMakeInvalid. B13.10.36: DoNotGoToSD is 1 in SnpUnique and those three.
    function automatic bit spec_snp_fields_ok(chi_snp_opcode_e op, bit ret, bit dngsd);
        bit cmo = op == CHI_SNP_CLEAN_SHARED || op == CHI_SNP_CLEAN_INVALID || op == CHI_SNP_MAKE_INVALID;
        if (cmo && ret) return 1'b0;
        if ((cmo || op == CHI_SNP_UNIQUE) && !dngsd) return 1'b0;
        return 1'b1;
    endfunction
    // Table B9.15: SnpResp carries OK or NDERR, snoop data OK or DERR.
    function automatic bit spec_snp_resperr_ok(bit data, chi_resperr_e e);
        return e == CHI_RESPERR_OK || e == (data ? CHI_RESPERR_DERR : CHI_RESPERR_NDERR);
    endfunction
endpackage
