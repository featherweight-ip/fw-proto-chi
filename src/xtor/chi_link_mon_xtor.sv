// Passive pin-level monitor for one CHI link, both directions (design §6.2).
// It samples FLITV/FLIT on every channel of the link and queues each flit,
// in wire format and stamped with the time, in its chi_link_mon_xtor_if.
// chi_link_mon_xtor_bridge drains the queue, drops link flits and publishes
// the rest through chi_mon_if. Ties nothing, drives nothing.
//
// Directions are named from the node's side: UP = node -> interconnect.
// An RN link has UP REQ/RSP/DAT and DOWN RSP/DAT/SNP; an SN link has UP
// RSP/DAT and DOWN REQ/DAT. Tie an absent channel's FLITV low.
module chi_link_mon_xtor
    import chi_types_pkg::*;
#(
    parameter chi_link_param_t P = CHI_LINK_PARAM_DEFAULT,
    parameter string LINK = "rn",
    localparam int REQ_W = chi_req_flit_w(P),
    localparam int RSP_W = chi_rsp_flit_w(P),
    localparam int SNP_W = chi_snp_flit_w(P),
    localparam int DAT_W = chi_dat_flit_w(P)
) (
    input wire             clock,
    input wire             reset,
    input wire             up_req_v,  input wire [REQ_W-1:0] up_req_flit,
    input wire             up_rsp_v,  input wire [RSP_W-1:0] up_rsp_flit,
    input wire             up_dat_v,  input wire [DAT_W-1:0] up_dat_flit,
    input wire             dn_req_v,  input wire [REQ_W-1:0] dn_req_flit,
    input wire             dn_rsp_v,  input wire [RSP_W-1:0] dn_rsp_flit,
    input wire             dn_snp_v,  input wire [SNP_W-1:0] dn_snp_flit,
    input wire             dn_dat_v,  input wire [DAT_W-1:0] dn_dat_flit
);
    chi_link_mon_xtor_if u_if (.clock, .reset);

    initial begin
        u_if.p    = P;
        u_if.link = LINK;
    end

    always @(posedge clock) begin
        if (!reset) begin
            if (up_req_v) u_if.push(0, CHI_CH_REQ, CHI_WIRE_W_MAX'(up_req_flit));
            if (up_rsp_v) u_if.push(0, CHI_CH_RSP, CHI_WIRE_W_MAX'(up_rsp_flit));
            if (up_dat_v) u_if.push(0, CHI_CH_DAT, CHI_WIRE_W_MAX'(up_dat_flit));
            if (dn_req_v) u_if.push(1, CHI_CH_REQ, CHI_WIRE_W_MAX'(dn_req_flit));
            if (dn_rsp_v) u_if.push(1, CHI_CH_RSP, CHI_WIRE_W_MAX'(dn_rsp_flit));
            if (dn_snp_v) u_if.push(1, CHI_CH_SNP, CHI_WIRE_W_MAX'(dn_snp_flit));
            if (dn_dat_v) u_if.push(1, CHI_CH_DAT, CHI_WIRE_W_MAX'(dn_dat_flit));
        end
    end
endmodule
