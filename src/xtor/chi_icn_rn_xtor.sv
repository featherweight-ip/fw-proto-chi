// Signal-level CHI link transactor for the interconnect side of an RN link: TX
// RSP/DAT/SNP, RX REQ/RSP/DAT. The pins face an RN. (design §6.2).
// Pins named as in IHI0050H B13.8; the class side is u_if, a
// chi_link_xtor_if, bound with `fw_root_bind_socket/mirror and the matching
// bridge (design §3.4).
`include "chi_xtor_macros.svh"

module chi_icn_rn_xtor
    import chi_types_pkg::*;
#(
    parameter chi_link_param_t P = CHI_LINK_PARAM_DEFAULT,
    parameter int DEPTH = 5,
    localparam int REQ_W = chi_req_flit_w(P),
    localparam int RSP_W = chi_rsp_flit_w(P),
    localparam int SNP_W = chi_snp_flit_w(P),
    localparam int DAT_W = chi_dat_flit_w(P)
) (
    input wire clock,
    input wire reset,
    `CHI_TX_PINS(TXRSP, RSP_W),
    `CHI_TX_PINS(TXDAT, DAT_W),
    `CHI_TX_PINS(TXSNP, SNP_W),
    `CHI_RX_PINS(RXREQ, REQ_W),
    `CHI_RX_PINS(RXRSP, RSP_W),
    `CHI_RX_PINS(RXDAT, DAT_W),
    `CHI_LINK_PINS
);
    chi_link_xtor_if u_if (.clock, .reset);

    // A role uses some of the node's channels; the rest are left open.
    /* verilator lint_off PINCONNECTEMPTY */
    chi_link_node #(
        .P(P), .DEPTH(DEPTH),
        .TX_REQ(0), .TX_RSP(1), .TX_SNP(1), .TX_DAT(1),
        .RX_REQ(1), .RX_RSP(1), .RX_SNP(0), .RX_DAT(1)
    ) u_node (
        .clock, .reset, .xif(u_if),
        `CHI_NODE_TX_OFF(req),
        `CHI_NODE_TX(rsp, TXRSP),
        `CHI_NODE_TX(snp, TXSNP),
        `CHI_NODE_TX(dat, TXDAT),
        `CHI_NODE_RX(req, RXREQ),
        `CHI_NODE_RX(rsp, RXRSP),
        `CHI_NODE_RX_OFF(snp),
        `CHI_NODE_RX(dat, RXDAT),
        `CHI_NODE_LINK);
    /* verilator lint_on PINCONNECTEMPTY */
endmodule
