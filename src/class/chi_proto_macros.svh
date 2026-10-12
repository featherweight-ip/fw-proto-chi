`ifndef INCLUDED_CHI_PROTO_MACROS_SVH
`define INCLUDED_CHI_PROTO_MACROS_SVH
`include "fw_hdl_macros.svh"

// ----------------------------------------------------------------------
// IMP macros for the CHI L1 link sides (design §3.3, §5.1). Each stamps a
// member NAME that is both the socket/mirror and its inbound imp; inbound
// channel <ch> lands on IMP's NAME``_<ch>(f). Use inside a component body
// with a trailing `;`, and construct in build(): NAME = new(this);
//
//   `FW_CHI_RN_SOCKET_IMP(IMP, NAME)  RN side:  NAME_rsp, NAME_dat, NAME_snp
//   `FW_CHI_RN_MIRROR_IMP(IMP, NAME)  ICN side: NAME_req, NAME_rsp, NAME_dat
//   `FW_CHI_SN_SOCKET_IMP(IMP, NAME)  SN side:  NAME_req, NAME_dat
//   `FW_CHI_SN_MIRROR_IMP(IMP, NAME)  ICN side: NAME_rsp, NAME_dat
// ----------------------------------------------------------------------

`define FW_CHI_RN_SOCKET_IMP(IMP, NAME) \
    `FW_SOCKET_IMP_BEGIN(chi_rn_tx_if, chi_rn_rx_if, IMP, NAME) \
        virtual task rsp(input chi_rsp_flit_t f); m_imp.NAME``_rsp(f); endtask \
        virtual task dat(input chi_dat_flit_t f); m_imp.NAME``_dat(f); endtask \
        virtual task snp(input chi_snp_flit_t f); m_imp.NAME``_snp(f); endtask \
    `FW_SOCKET_IMP_END(NAME)

`define FW_CHI_RN_MIRROR_IMP(IMP, NAME) \
    `FW_MIRROR_IMP_BEGIN(chi_rn_tx_if, chi_rn_rx_if, IMP, NAME) \
        virtual task req(input chi_req_flit_t f); m_imp.NAME``_req(f); endtask \
        virtual task rsp(input chi_rsp_flit_t f); m_imp.NAME``_rsp(f); endtask \
        virtual task dat(input chi_dat_flit_t f); m_imp.NAME``_dat(f); endtask \
    `FW_MIRROR_IMP_END(NAME)

`define FW_CHI_SN_SOCKET_IMP(IMP, NAME) \
    `FW_SOCKET_IMP_BEGIN(chi_sn_tx_if, chi_sn_rx_if, IMP, NAME) \
        virtual task req(input chi_req_flit_t f); m_imp.NAME``_req(f); endtask \
        virtual task dat(input chi_dat_flit_t f); m_imp.NAME``_dat(f); endtask \
    `FW_SOCKET_IMP_END(NAME)

`define FW_CHI_SN_MIRROR_IMP(IMP, NAME) \
    `FW_MIRROR_IMP_BEGIN(chi_sn_tx_if, chi_sn_rx_if, IMP, NAME) \
        virtual task rsp(input chi_rsp_flit_t f); m_imp.NAME``_rsp(f); endtask \
        virtual task dat(input chi_dat_flit_t f); m_imp.NAME``_dat(f); endtask \
    `FW_MIRROR_IMP_END(NAME)

// `FW_CHI_XACT_IMP(IMP, NAME): export NAME providing chi_xact_if; xact()
// redirects to IMP's NAME``_xact(rsp, req). Construct in build(): NAME = new(this);
`define FW_CHI_XACT_IMP(IMP, NAME) \
    class NAME``_imp_t extends fw_export #(chi_xact_if) implements chi_xact_if; \
        local IMP m_imp; \
        function new(IMP imp); \
            super.new(`"NAME`", imp, this); \
            m_imp = imp; \
        endfunction \
        virtual task xact(output chi_xact_rsp_t rsp, input chi_xact_req_t req); \
            m_imp.NAME``_xact(rsp, req); \
        endtask \
    endclass \
    NAME``_imp_t NAME

`endif /* INCLUDED_CHI_PROTO_MACROS_SVH */
