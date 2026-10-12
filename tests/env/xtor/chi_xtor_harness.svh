// `xtor` view harness body (design §7.1), shared by every level; the
// including file defines CHI_HARNESS, CHI_ENV_T and the four CHI_EP_*
// endpoints exactly as for chi_tlm_harness.svh. Every link bind goes
// through a bridge, a signal-level transactor, real CHI pins, the opposite
// transactor and its bridge. The unit tests are the same files as in `tlm`.
//
//   RN side -> chi_rn_xtor_bridge -> u_rn ==pins== u_icn_rn -> chi_icn_rn_xtor_bridge -> ICN side
//   SN side -> chi_sn_xtor_bridge -> u_sn ==pins== u_icn_sn -> chi_icn_sn_xtor_bridge -> HN side
//
// A chi_link_checker sits on every channel and a chi_link_ctrl_checker on
// every component's handshake outputs, so any pin-level violation during a
// test stops the simulation.
`include "fw_hdl_macros.svh"

// One channel's wires between a transmitter and a receiver.
`define CHI_CH_WIRES(N, W) \
    wire N``_pend, N``_v, N``_lcrdv; \
    wire [W-1:0] N``_flit;
`define CHI_TX_TO(PFX, N)  .PFX``FLITPEND(N``_pend), .PFX``FLITV(N``_v), .PFX``FLIT(N``_flit), .PFX``LCRDV(N``_lcrdv)
`define CHI_RX_FROM(PFX, N) .PFX``FLITPEND(N``_pend), .PFX``FLITV(N``_v), .PFX``FLIT(N``_flit), .PFX``LCRDV(N``_lcrdv)
`define CHI_CHECK(N, REQ, ACK) \
    chi_link_checker u_chk_``N (.clock, .reset, .linkactivereq(REQ), .linkactiveack(ACK), \
        .flitpend(N``_pend), .flitv(N``_v), .lcrdv(N``_lcrdv), .credits());

module `CHI_HARNESS;
    import fw_hdl_pkg::*;
    import chi_types_pkg::*;
    import fw_proto_chi_xtor_pkg::*;
    import chi_test_pkg::*;

    class chi_env_xtor extends `CHI_ENV_T;
        function new(string name, fw_component parent); super.new(name, parent); endfunction
    endclass

    localparam chi_link_param_t P = chi_test_pkg::CHI_TEST_PARAM;
    localparam int REQ_W = chi_req_flit_w(P);
    localparam int RSP_W = chi_rsp_flit_w(P);
    localparam int SNP_W = chi_snp_flit_w(P);
    localparam int DAT_W = chi_dat_flit_w(P);

    reg clock = 0, reset = 1;
    always #5 clock = ~clock;
    initial begin
        chi_test_pkg::view_timed = 1'b1;
        repeat (2) @(posedge clock);
        reset = 0;
    end

    // Reset on request (chi_test_pkg::request_reset): forget the old env
    // so wait_ready() waits for the new tree, then pulse reset.
    always @(posedge clock) begin
        if (chi_test_pkg::reset_req && !reset) begin
            chi_env_base::inst = null;
            reset <= 1'b1;
            repeat (3) @(posedge clock);
            reset <= 1'b0;
            chi_test_pkg::reset_req = 1'b0;
        end
    end

    // ---- RN link
    `CHI_CH_WIRES(rnl_req_up, REQ_W)
    `CHI_CH_WIRES(rnl_rsp_up, RSP_W)
    `CHI_CH_WIRES(rnl_dat_up, DAT_W)
    `CHI_CH_WIRES(rnl_rsp_dn, RSP_W)
    `CHI_CH_WIRES(rnl_dat_dn, DAT_W)
    `CHI_CH_WIRES(rnl_snp_dn, SNP_W)
    wire rnl_a_txreq, rnl_a_rxack, rnl_b_txreq, rnl_b_rxack, rnl_a_sact, rnl_b_sact;

    chi_rn_xtor #(.P(P)) u_rn (
        .clock,
        .reset,
        `CHI_TX_TO(TXREQ, rnl_req_up),
        `CHI_TX_TO(TXRSP, rnl_rsp_up),
        `CHI_TX_TO(TXDAT, rnl_dat_up),
        `CHI_RX_FROM(RXRSP, rnl_rsp_dn),
        `CHI_RX_FROM(RXDAT, rnl_dat_dn),
        `CHI_RX_FROM(RXSNP, rnl_snp_dn),
        .TXLINKACTIVEREQ(rnl_a_txreq),
        .TXLINKACTIVEACK(rnl_b_rxack),
        .RXLINKACTIVEREQ(rnl_b_txreq),
        .RXLINKACTIVEACK(rnl_a_rxack),
        .TXSACTIVE(rnl_a_sact),
        .RXSACTIVE(rnl_b_sact));

    chi_icn_rn_xtor #(.P(P)) u_icn_rn (
        .clock,
        .reset,
        `CHI_TX_TO(TXRSP, rnl_rsp_dn),
        `CHI_TX_TO(TXDAT, rnl_dat_dn),
        `CHI_TX_TO(TXSNP, rnl_snp_dn),
        `CHI_RX_FROM(RXREQ, rnl_req_up),
        `CHI_RX_FROM(RXRSP, rnl_rsp_up),
        `CHI_RX_FROM(RXDAT, rnl_dat_up),
        .TXLINKACTIVEREQ(rnl_b_txreq),
        .TXLINKACTIVEACK(rnl_a_rxack),
        .RXLINKACTIVEREQ(rnl_a_txreq),
        .RXLINKACTIVEACK(rnl_b_rxack),
        .TXSACTIVE(rnl_b_sact),
        .RXSACTIVE(rnl_a_sact));

    `CHI_CHECK(rnl_req_up, rnl_a_txreq, rnl_b_rxack)
    `CHI_CHECK(rnl_rsp_up, rnl_a_txreq, rnl_b_rxack)
    `CHI_CHECK(rnl_dat_up, rnl_a_txreq, rnl_b_rxack)
    `CHI_CHECK(rnl_rsp_dn, rnl_b_txreq, rnl_a_rxack)
    `CHI_CHECK(rnl_dat_dn, rnl_b_txreq, rnl_a_rxack)
    `CHI_CHECK(rnl_snp_dn, rnl_b_txreq, rnl_a_rxack)
    chi_link_ctrl_checker u_cchk_u_rn (.clock, .reset, .txlinkactivereq(rnl_a_txreq), .rxlinkactiveack(rnl_a_rxack));
    chi_link_ctrl_checker u_cchk_u_icn_rn (.clock, .reset, .txlinkactivereq(rnl_b_txreq), .rxlinkactiveack(rnl_b_rxack));

    // ---- SN link
    `CHI_CH_WIRES(snl_rsp_up, RSP_W)
    `CHI_CH_WIRES(snl_dat_up, DAT_W)
    `CHI_CH_WIRES(snl_req_dn, REQ_W)
    `CHI_CH_WIRES(snl_dat_dn, DAT_W)
    wire snl_a_txreq, snl_a_rxack, snl_b_txreq, snl_b_rxack, snl_a_sact, snl_b_sact;

    chi_sn_xtor #(.P(P)) u_sn (
        .clock,
        .reset,
        `CHI_TX_TO(TXRSP, snl_rsp_up),
        `CHI_TX_TO(TXDAT, snl_dat_up),
        `CHI_RX_FROM(RXREQ, snl_req_dn),
        `CHI_RX_FROM(RXDAT, snl_dat_dn),
        .TXLINKACTIVEREQ(snl_a_txreq),
        .TXLINKACTIVEACK(snl_b_rxack),
        .RXLINKACTIVEREQ(snl_b_txreq),
        .RXLINKACTIVEACK(snl_a_rxack),
        .TXSACTIVE(snl_a_sact),
        .RXSACTIVE(snl_b_sact));

    chi_icn_sn_xtor #(.P(P)) u_icn_sn (
        .clock,
        .reset,
        `CHI_TX_TO(TXREQ, snl_req_dn),
        `CHI_TX_TO(TXDAT, snl_dat_dn),
        `CHI_RX_FROM(RXRSP, snl_rsp_up),
        `CHI_RX_FROM(RXDAT, snl_dat_up),
        .TXLINKACTIVEREQ(snl_b_txreq),
        .TXLINKACTIVEACK(snl_a_rxack),
        .RXLINKACTIVEREQ(snl_a_txreq),
        .RXLINKACTIVEACK(snl_b_rxack),
        .TXSACTIVE(snl_b_sact),
        .RXSACTIVE(snl_a_sact));

    `CHI_CHECK(snl_rsp_up, snl_a_txreq, snl_b_rxack)
    `CHI_CHECK(snl_dat_up, snl_a_txreq, snl_b_rxack)
    `CHI_CHECK(snl_req_dn, snl_b_txreq, snl_a_rxack)
    `CHI_CHECK(snl_dat_dn, snl_b_txreq, snl_a_rxack)
    chi_link_ctrl_checker u_cchk_u_sn (.clock, .reset, .txlinkactivereq(snl_a_txreq), .rxlinkactiveack(snl_a_rxack));
    chi_link_ctrl_checker u_cchk_u_icn_sn (.clock, .reset, .txlinkactivereq(snl_b_txreq), .rxlinkactiveack(snl_b_rxack));

    // ---- pin monitors, one per link, publishing to the env's recorder
    chi_link_mon_xtor #(.P(P), .LINK("rn")) u_mon_rn (.clock, .reset,
        .up_req_v(rnl_req_up_v), .up_req_flit(rnl_req_up_flit),
        .up_rsp_v(rnl_rsp_up_v), .up_rsp_flit(rnl_rsp_up_flit),
        .up_dat_v(rnl_dat_up_v), .up_dat_flit(rnl_dat_up_flit),
        .dn_req_v(1'b0),         .dn_req_flit('0),
        .dn_rsp_v(rnl_rsp_dn_v), .dn_rsp_flit(rnl_rsp_dn_flit),
        .dn_snp_v(rnl_snp_dn_v), .dn_snp_flit(rnl_snp_dn_flit),
        .dn_dat_v(rnl_dat_dn_v), .dn_dat_flit(rnl_dat_dn_flit));
    chi_link_mon_xtor #(.P(P), .LINK("sn")) u_mon_sn (.clock, .reset,
        .up_req_v(1'b0),         .up_req_flit('0),
        .up_rsp_v(snl_rsp_up_v), .up_rsp_flit(snl_rsp_up_flit),
        .up_dat_v(snl_dat_up_v), .up_dat_flit(snl_dat_up_flit),
        .dn_req_v(snl_req_dn_v), .dn_req_flit(snl_req_dn_flit),
        .dn_rsp_v(1'b0),         .dn_rsp_flit('0),
        .dn_snp_v(1'b0),         .dn_snp_flit('0),
        .dn_dat_v(snl_dat_dn_v), .dn_dat_flit(snl_dat_dn_flit));

    // ---- the class tree, bound to the pins
    `fw_root_begin(chi_env_xtor, u_root, clock, reset)
        `fw_root_bind_socket(`CHI_EP_RN,     u_rn.u_if,     chi_rn_xtor_bridge)
        `fw_root_bind_mirror(`CHI_EP_ICN_RN, u_icn_rn.u_if, chi_icn_rn_xtor_bridge)
        `fw_root_bind_socket(`CHI_EP_SN,     u_sn.u_if,     chi_sn_xtor_bridge)
        `fw_root_bind_mirror(`CHI_EP_ICN_SN, u_icn_sn.u_if, chi_icn_sn_xtor_bridge)
        `fw_root_bind_port(rn_ctrl,      u_rn.u_if,     chi_link_ctrl_xtor_bridge)
        `fw_root_bind_port(icn_rn_ctrl,  u_icn_rn.u_if, chi_link_ctrl_xtor_bridge)
        `fw_root_bind_port(sn_ctrl,      u_sn.u_if,     chi_link_ctrl_xtor_bridge)
        `fw_root_bind_port(icn_sn_ctrl,  u_icn_sn.u_if, chi_link_ctrl_xtor_bridge)
        `fw_root_bind_export(fan.in,     u_mon_rn.u_if, chi_link_mon_xtor_bridge)
        `fw_root_bind_export(fan.in,     u_mon_sn.u_if, chi_link_mon_xtor_bridge)
    `fw_root_end
endmodule
