// Lint elaboration top (design §8): every synthesizable module of the kit,
// at the default link configuration, so Verilator's elaboration-time checks
// (width, latch, unused, undriven) see all of it. Ports left open on purpose.
module chi_lint_top
    import chi_types_pkg::*;
(
    input logic clock,
    input logic reset
);
    localparam chi_link_param_t P = CHI_LINK_PARAM_DEFAULT;
    localparam int REQ_W = chi_req_flit_w(P);
    localparam int RSP_W = chi_rsp_flit_w(P);
    localparam int SNP_W = chi_snp_flit_w(P);
    localparam int DAT_W = chi_dat_flit_w(P);

    // An RN facing an ICN, back to back on the RN link.
    wire q_pend, q_v, q_crd;  wire [REQ_W-1:0] q_flit;
    wire r_pend, r_v, r_crd;  wire [RSP_W-1:0] r_flit;
    wire d_pend, d_v, d_crd;  wire [DAT_W-1:0] d_flit;
    wire r2_pend, r2_v, r2_crd; wire [RSP_W-1:0] r2_flit;
    wire d2_pend, d2_v, d2_crd; wire [DAT_W-1:0] d2_flit;
    wire s_pend, s_v, s_crd;  wire [SNP_W-1:0] s_flit;
    wire a_txreq, a_rxack, b_txreq, b_rxack, a_sact, b_sact;

    chi_rn_xtor #(.P(P)) u_rn (
        .clock, .reset,
        .TXREQFLITPEND(q_pend), .TXREQFLITV(q_v), .TXREQFLIT(q_flit), .TXREQLCRDV(q_crd),
        .TXRSPFLITPEND(r_pend), .TXRSPFLITV(r_v), .TXRSPFLIT(r_flit), .TXRSPLCRDV(r_crd),
        .TXDATFLITPEND(d_pend), .TXDATFLITV(d_v), .TXDATFLIT(d_flit), .TXDATLCRDV(d_crd),
        .RXRSPFLITPEND(r2_pend), .RXRSPFLITV(r2_v), .RXRSPFLIT(r2_flit), .RXRSPLCRDV(r2_crd),
        .RXDATFLITPEND(d2_pend), .RXDATFLITV(d2_v), .RXDATFLIT(d2_flit), .RXDATLCRDV(d2_crd),
        .RXSNPFLITPEND(s_pend), .RXSNPFLITV(s_v), .RXSNPFLIT(s_flit), .RXSNPLCRDV(s_crd),
        .TXLINKACTIVEREQ(a_txreq), .TXLINKACTIVEACK(b_rxack),
        .RXLINKACTIVEREQ(b_txreq), .RXLINKACTIVEACK(a_rxack),
        .TXSACTIVE(a_sact), .RXSACTIVE(b_sact));

    chi_icn_rn_xtor #(.P(P)) u_icn (
        .clock, .reset,
        .RXREQFLITPEND(q_pend), .RXREQFLITV(q_v), .RXREQFLIT(q_flit), .RXREQLCRDV(q_crd),
        .RXRSPFLITPEND(r_pend), .RXRSPFLITV(r_v), .RXRSPFLIT(r_flit), .RXRSPLCRDV(r_crd),
        .RXDATFLITPEND(d_pend), .RXDATFLITV(d_v), .RXDATFLIT(d_flit), .RXDATLCRDV(d_crd),
        .TXRSPFLITPEND(r2_pend), .TXRSPFLITV(r2_v), .TXRSPFLIT(r2_flit), .TXRSPLCRDV(r2_crd),
        .TXDATFLITPEND(d2_pend), .TXDATFLITV(d2_v), .TXDATFLIT(d2_flit), .TXDATLCRDV(d2_crd),
        .TXSNPFLITPEND(s_pend), .TXSNPFLITV(s_v), .TXSNPFLIT(s_flit), .TXSNPLCRDV(s_crd),
        .TXLINKACTIVEREQ(b_txreq), .TXLINKACTIVEACK(a_rxack),
        .RXLINKACTIVEREQ(a_txreq), .RXLINKACTIVEACK(b_rxack),
        .TXSACTIVE(b_sact), .RXSACTIVE(a_sact));

    // A passive monitor on the same link.
    chi_link_mon_xtor #(.P(P), .LINK("rn")) u_mon (
        .clock, .reset,
        .up_req_v(q_v),  .up_req_flit(q_flit),
        .up_rsp_v(r_v),  .up_rsp_flit(r_flit),
        .up_dat_v(d_v),  .up_dat_flit(d_flit),
        .dn_req_v(1'b0), .dn_req_flit('0),
        .dn_rsp_v(r2_v), .dn_rsp_flit(r2_flit),
        .dn_snp_v(s_v),  .dn_snp_flit(s_flit),
        .dn_dat_v(d2_v), .dn_dat_flit(d2_flit));
endmodule
