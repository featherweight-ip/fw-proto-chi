// L1 channel APIs (design §5.1): one interface class per (link, direction),
// one task per channel, one protocol flit per call.
//
// The L1 contract, in every implementation (direct TLM bind or pins):
//   * a call returns when the flit has been accepted by the other side (TLM)
//     or credited and sent (pins);
//   * per channel, flits arrive in call order, unchanged (masked to the link
//     configuration, chi_link_cfg::mask_*), never dropped or duplicated;
//   * channels are independent -- a call on one never waits on another;
//   * link flits (LCrdReturn, opcode 0) never cross L1.
//
// Every method is a task: a pin-level implementation blocks for credit.

// RN -> ICN (the RN's TX channels).
interface class chi_rn_tx_if;
    pure virtual task req(input chi_req_flit_t f);
    pure virtual task rsp(input chi_rsp_flit_t f);
    pure virtual task dat(input chi_dat_flit_t f);
endclass

// ICN -> RN (the RN's RX channels). RN-I has no SNP channel (design §5.1).
interface class chi_rn_rx_if;
    pure virtual task rsp(input chi_rsp_flit_t f);
    pure virtual task dat(input chi_dat_flit_t f);
    pure virtual task snp(input chi_snp_flit_t f);
endclass

// ICN -> SN (the SN's RX channels).
interface class chi_sn_rx_if;
    pure virtual task req(input chi_req_flit_t f);
    pure virtual task dat(input chi_dat_flit_t f);
endclass

// SN -> ICN (the SN's TX channels).
interface class chi_sn_tx_if;
    pure virtual task rsp(input chi_rsp_flit_t f);
    pure virtual task dat(input chi_dat_flit_t f);
endclass

// The two link shapes. <I, E> is named from the NODE's side: I is what the
// node sends, E is what it receives. The node holds the socket; the
// interconnect (or a bridge to pins standing in for it) holds the mirror.
typedef fw_socket #(chi_rn_tx_if, chi_rn_rx_if) chi_rn_socket_t;   // RN side
typedef fw_mirror #(chi_rn_tx_if, chi_rn_rx_if) chi_rn_mirror_t;   // ICN side
typedef fw_socket #(chi_sn_tx_if, chi_sn_rx_if) chi_sn_socket_t;   // SN side
typedef fw_mirror #(chi_sn_tx_if, chi_sn_rx_if) chi_sn_mirror_t;   // ICN side
