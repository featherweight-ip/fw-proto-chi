// The default snoop handler (design §5.2, K.07): answers an RN-F adapter's
// snoops from a simple line store -- each line's CHI state and data -- that
// its user keeps (set_line() after each transaction). Bind it to the
// adapter: rnf.snp.connect(dflt.xp).
//
// The B4.11.1 hazard: once a read's first data packet is in
// (read_data_first(), from the adapter), a snoop to that line waits until
// the user has installed the whole read (set_line()).
//
// The answer: among the responses the B4.8 snoopee relation permits for the
// line's state (chi_coh_snp_ok), the one with data first (pref_data = 1) or
// without (0), then the one that keeps the most state (UD, UC, UCE, SC, I);
// never SD or a partial response. The line takes the answer's final state.
class chi_snp_default extends fw_component implements chi_snp_handler_if;
    fw_export #(chi_snp_handler_if) xp;
    bit                             pref_data = 1;
    int unsigned                    n_snoops;
    int unsigned                    n_waited;      // snoops that waited for a read's data

    local chi_cstate_e   m_st[chi_addr_t];
    local logic [511:0]  m_data[chi_addr_t];
    local bit            m_partial[chi_addr_t];
    local int unsigned   m_ev;

    function new(string name, fw_component parent);
        super.new(name, parent);
        xp = new("xp", this, this);
    endfunction

    static function chi_addr_t line_of(chi_addr_t a); return {a[CHI_ADDR_W_MAX-1:6], 6'b0}; endfunction

    // ---- the line store (the user's) ----------------------------------------------------
    function chi_cstate_e state(chi_addr_t a);
        chi_addr_t la = line_of(a);
        return m_st.exists(la) ? m_st[la] : CHI_CS_I;
    endfunction

    function logic [511:0] data(chi_addr_t a);
        chi_addr_t la = line_of(a);
        return m_data.exists(la) ? m_data[la] : '0;
    endfunction

    // The line is now in st with this data; a read of it is complete.
    function void set_line(chi_addr_t a, chi_cstate_e st, logic [511:0] d = '0);
        chi_addr_t la = line_of(a);
        m_st[la]   = st;
        m_data[la] = d;
        m_partial.delete(la);
        m_ev++;
    endfunction

    function void clear();
        m_st.delete();
        m_data.delete();
        m_partial.delete();
        n_snoops = 0;
        n_waited = 0;
        m_ev++;
    endfunction

    // ---- chi_snp_handler_if --------------------------------------------------------------
    virtual function void read_data_first(chi_addr_t addr, chi_txnid_t txn_id);
        m_partial[line_of(addr)] = 1;
        m_ev++;
    endfunction

    virtual task snoop(output chi_snp_result_t res, input chi_snp_req_t req);
        chi_addr_t     la = line_of(req.addr);
        chi_coh_kind_e k;
        n_snoops++;
        if (m_partial.exists(la)) begin
            n_waited++;
            while (m_partial.exists(la)) begin
                int unsigned seen = m_ev;
                wait (m_ev != seen);
            end
        end
        res.from = state(la);
        res.line = data(la);
        if (!choose(req, res.from, k, res.resp, res.fin)) begin
            // Nothing permitted (a snoop the rules do not cover): answer
            // SnpResp_I; the adapter reports it.
            k = CHI_CK_SNP_RESP;  res.resp = CHI_RESP_I;  res.fin = CHI_CS_I;
        end
        res.data = (k == CHI_CK_SNP_RESP_DATA);
        m_st[la] = res.fin;
        if (res.fin == CHI_CS_I) m_data.delete(la);
        m_ev++;
    endtask

    local function bit choose(chi_snp_req_t req, chi_cstate_e s, output chi_coh_kind_e k,
                              output logic [2:0] resp, output chi_cstate_e fin);
        chi_coh_kind_e kinds[2];
        chi_cstate_e   fins[5]  = '{CHI_CS_UD, CHI_CS_UC, CHI_CS_UCE, CHI_CS_SC, CHI_CS_I};
        logic [2:0]    resps[6] = '{CHI_RESP_UC_PD, CHI_RESP_SC_PD, CHI_RESP_I_PD,
                                    CHI_RESP_UC, CHI_RESP_SC, CHI_RESP_I};
        kinds[0] = pref_data ? CHI_CK_SNP_RESP_DATA : CHI_CK_SNP_RESP;
        kinds[1] = pref_data ? CHI_CK_SNP_RESP : CHI_CK_SNP_RESP_DATA;
        foreach (kinds[i]) foreach (fins[j]) foreach (resps[r])
            if (chi_coh_snp_ok(req.opcode, s, req.ret_to_src, req.dngsd, kinds[i], resps[r], fins[j])) begin
                k = kinds[i];  resp = resps[r];  fin = fins[j];
                return 1;
            end
        k = CHI_CK_SNP_RESP;  resp = CHI_RESP_I;  fin = CHI_CS_I;
        return 0;
    endfunction
endclass
