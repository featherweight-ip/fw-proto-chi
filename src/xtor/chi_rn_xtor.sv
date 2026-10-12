// Signal-level CHI link transactor for an RN (RN-F/D/I): TX REQ/RSP/DAT, RX
// RSP/DAT/SNP. The pins face an interconnect. (design §6.2).
// Pins named as in IHI0050H B13.8; the class side is u_if, a
// chi_link_xtor_if, bound with `fw_root_bind_socket/mirror and the matching
// bridge (design §3.4).
`include "chi_xtor_macros.svh"

module chi_rn_xtor
    import chi_types_pkg::*;
#(
    parameter chi_link_param_t P = CHI_LINK_PARAM_DEFAULT,
    parameter int DEPTH = 5,
    parameter bit HAS_SNP = 1,    // 0 for RN-I: no RXSNP channel
    localparam int REQ_W = chi_req_flit_w(P),
    localparam int RSP_W = chi_rsp_flit_w(P),
    localparam int SNP_W = chi_snp_flit_w(P),
    localparam int DAT_W = chi_dat_flit_w(P)
) (
    input wire clock,
    input wire reset,
    `CHI_TX_PINS(TXREQ, REQ_W),
    `CHI_TX_PINS(TXRSP, RSP_W),
    `CHI_TX_PINS(TXDAT, DAT_W),
    `CHI_RX_PINS(RXRSP, RSP_W),
    `CHI_RX_PINS(RXDAT, DAT_W),
    `CHI_RX_PINS(RXSNP, SNP_W),
    `CHI_LINK_PINS
);
    chi_link_xtor_if u_if (.clock, .reset);

    // A role uses some of the node's channels; the rest are left open.
    /* verilator lint_off PINCONNECTEMPTY */
    chi_link_node #(
        .P(P), .DEPTH(DEPTH),
        .TX_REQ(1), .TX_RSP(1), .TX_SNP(0), .TX_DAT(1),
        .RX_REQ(0), .RX_RSP(1), .RX_SNP(HAS_SNP), .RX_DAT(1)
    ) u_node (
        .clock, .reset, .xif(u_if),
        `CHI_NODE_TX(req, TXREQ),
        `CHI_NODE_TX(rsp, TXRSP),
        `CHI_NODE_TX_OFF(snp),
        `CHI_NODE_TX(dat, TXDAT),
        `CHI_NODE_RX_OFF(req),
        `CHI_NODE_RX(rsp, RXRSP),
        `CHI_NODE_RX(snp, RXSNP),
        `CHI_NODE_RX(dat, RXDAT),
        `CHI_NODE_LINK);
    /* verilator lint_on PINCONNECTEMPTY */
endmodule
