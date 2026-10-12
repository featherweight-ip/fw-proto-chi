// The signal-level body shared by every CHI link transactor (design §6.1-6.2):
// one chi_link_tx_core per enabled transmit channel, one chi_link_rx_core per
// enabled receive channel, and the chi_link_ctrl_core, all joined to the
// class-facing chi_link_xtor_if. The four role wrappers (chi_rn_xtor, ...)
// only choose which channels exist and name the pins as the spec does.
//
// Pin widths follow the link parameters P (B13.9). Disabled channels keep
// their ports (tie them off) and never accept or deliver a flit.
module chi_link_node
    import chi_types_pkg::*;
#(
    parameter chi_link_param_t P = CHI_LINK_PARAM_DEFAULT,
    // Receive buffer = L-credits per channel (1..15). 5 is the cores' credit
    // round trip: the smallest depth that sustains a flit per cycle (fv-sizing).
    parameter int DEPTH = 5,
    parameter int IDLE_CYCLES = 16, // idle cycles in RUN before a local deactivation
    parameter bit TX_REQ = 0, parameter bit TX_RSP = 0, parameter bit TX_SNP = 0, parameter bit TX_DAT = 0,
    parameter bit RX_REQ = 0, parameter bit RX_RSP = 0, parameter bit RX_SNP = 0, parameter bit RX_DAT = 0
) (
    input  logic clock,
    input  logic reset,
    chi_link_xtor_if xif,
    output logic                     tx_req_flitpend,
    output logic                     tx_req_flitv,
    output logic [chi_req_flit_w(P)-1:0] tx_req_flit,
    input  logic                     tx_req_lcrdv,
    input  logic                     rx_req_flitpend,
    input  logic                     rx_req_flitv,
    input  logic [chi_req_flit_w(P)-1:0] rx_req_flit,
    output logic                     rx_req_lcrdv,
    output logic                     tx_rsp_flitpend,
    output logic                     tx_rsp_flitv,
    output logic [chi_rsp_flit_w(P)-1:0] tx_rsp_flit,
    input  logic                     tx_rsp_lcrdv,
    input  logic                     rx_rsp_flitpend,
    input  logic                     rx_rsp_flitv,
    input  logic [chi_rsp_flit_w(P)-1:0] rx_rsp_flit,
    output logic                     rx_rsp_lcrdv,
    output logic                     tx_snp_flitpend,
    output logic                     tx_snp_flitv,
    output logic [chi_snp_flit_w(P)-1:0] tx_snp_flit,
    input  logic                     tx_snp_lcrdv,
    input  logic                     rx_snp_flitpend,
    input  logic                     rx_snp_flitv,
    input  logic [chi_snp_flit_w(P)-1:0] rx_snp_flit,
    output logic                     rx_snp_lcrdv,
    output logic                     tx_dat_flitpend,
    output logic                     tx_dat_flitv,
    output logic [chi_dat_flit_w(P)-1:0] tx_dat_flit,
    input  logic                     tx_dat_lcrdv,
    input  logic                     rx_dat_flitpend,
    input  logic                     rx_dat_flitv,
    input  logic [chi_dat_flit_w(P)-1:0] rx_dat_flit,
    output logic                     rx_dat_lcrdv,
    output logic txlinkactivereq,
    input  logic txlinkactiveack,
    input  logic rxlinkactivereq,
    output logic rxlinkactiveack,
    output logic txsactive,
    input  logic rxsactive
);
    // ---- REQ
    localparam int REQ_W = chi_req_flit_w(P);
    logic tx_req_pend_any, rx_req_all_ret;
    if (TX_REQ) begin : g_tx_req
        logic [3:0] unused_credits;
        chi_link_tx_core #(.FLIT_W(REQ_W)) u_tx (
            .clock, .reset,
            .linkactivereq(txlinkactivereq), .linkactiveack(txlinkactiveack),
            .in_flit(xif.tx_flit[CHI_CH_REQ][REQ_W-1:0]), .in_valid(xif.tx_valid[CHI_CH_REQ]),
            .in_ready(xif.tx_ready[CHI_CH_REQ]),
            .flitpend(tx_req_flitpend), .flitv(tx_req_flitv), .flit(tx_req_flit),
            .lcrdv(tx_req_lcrdv), .credits(unused_credits));
        assign tx_req_pend_any = xif.tx_valid[CHI_CH_REQ];
    end else begin : g_no_tx_req
        assign xif.tx_ready[CHI_CH_REQ] = 1'b0;
        assign tx_req_flitpend = 1'b0;
        assign tx_req_flitv    = 1'b0;
        assign tx_req_flit     = '0;
        assign tx_req_pend_any = 1'b0;
        wire unused_tx_req = tx_req_lcrdv;
    end
    if (RX_REQ) begin : g_rx_req
        logic [3:0] unused_outstanding;
        logic [4:0] unused_occupancy;
        logic [REQ_W-1:0] out_flit;
        chi_link_rx_core #(.FLIT_W(REQ_W), .OPC_LSB(chi_req_opc_lsb(P)), .OPC_W(CHI_REQ_OPC_W), .DEPTH(DEPTH)) u_rx (
            .clock, .reset,
            .linkactivereq(rxlinkactivereq), .linkactiveack(rxlinkactiveack),
            .flitpend(rx_req_flitpend), .flitv(rx_req_flitv), .flit(rx_req_flit),
            .lcrdv(rx_req_lcrdv),
            .out_flit(out_flit), .out_valid(xif.rx_valid[CHI_CH_REQ]), .out_ready(xif.rx_ready[CHI_CH_REQ]),
            .outstanding(unused_outstanding), .all_returned(rx_req_all_ret), .occupancy(unused_occupancy));
        assign xif.rx_flit[CHI_CH_REQ] = CHI_WIRE_W_MAX'(out_flit);
    end else begin : g_no_rx_req
        assign xif.rx_valid[CHI_CH_REQ] = 1'b0;
        assign xif.rx_flit[CHI_CH_REQ]  = '0;
        assign rx_req_lcrdv    = 1'b0;
        assign rx_req_all_ret  = 1'b1;
        wire unused_rx_req = &{1'b0, rx_req_flitpend, rx_req_flit};
    end

    // ---- RSP
    localparam int RSP_W = chi_rsp_flit_w(P);
    logic tx_rsp_pend_any, rx_rsp_all_ret;
    if (TX_RSP) begin : g_tx_rsp
        logic [3:0] unused_credits;
        chi_link_tx_core #(.FLIT_W(RSP_W)) u_tx (
            .clock, .reset,
            .linkactivereq(txlinkactivereq), .linkactiveack(txlinkactiveack),
            .in_flit(xif.tx_flit[CHI_CH_RSP][RSP_W-1:0]), .in_valid(xif.tx_valid[CHI_CH_RSP]),
            .in_ready(xif.tx_ready[CHI_CH_RSP]),
            .flitpend(tx_rsp_flitpend), .flitv(tx_rsp_flitv), .flit(tx_rsp_flit),
            .lcrdv(tx_rsp_lcrdv), .credits(unused_credits));
        assign tx_rsp_pend_any = xif.tx_valid[CHI_CH_RSP];
    end else begin : g_no_tx_rsp
        assign xif.tx_ready[CHI_CH_RSP] = 1'b0;
        assign tx_rsp_flitpend = 1'b0;
        assign tx_rsp_flitv    = 1'b0;
        assign tx_rsp_flit     = '0;
        assign tx_rsp_pend_any = 1'b0;
        wire unused_tx_rsp = tx_rsp_lcrdv;
    end
    if (RX_RSP) begin : g_rx_rsp
        logic [3:0] unused_outstanding;
        logic [4:0] unused_occupancy;
        logic [RSP_W-1:0] out_flit;
        chi_link_rx_core #(.FLIT_W(RSP_W), .OPC_LSB(chi_rsp_opc_lsb(P)), .OPC_W(CHI_RSP_OPC_W), .DEPTH(DEPTH)) u_rx (
            .clock, .reset,
            .linkactivereq(rxlinkactivereq), .linkactiveack(rxlinkactiveack),
            .flitpend(rx_rsp_flitpend), .flitv(rx_rsp_flitv), .flit(rx_rsp_flit),
            .lcrdv(rx_rsp_lcrdv),
            .out_flit(out_flit), .out_valid(xif.rx_valid[CHI_CH_RSP]), .out_ready(xif.rx_ready[CHI_CH_RSP]),
            .outstanding(unused_outstanding), .all_returned(rx_rsp_all_ret), .occupancy(unused_occupancy));
        assign xif.rx_flit[CHI_CH_RSP] = CHI_WIRE_W_MAX'(out_flit);
    end else begin : g_no_rx_rsp
        assign xif.rx_valid[CHI_CH_RSP] = 1'b0;
        assign xif.rx_flit[CHI_CH_RSP]  = '0;
        assign rx_rsp_lcrdv    = 1'b0;
        assign rx_rsp_all_ret  = 1'b1;
        wire unused_rx_rsp = &{1'b0, rx_rsp_flitpend, rx_rsp_flit};
    end

    // ---- SNP
    localparam int SNP_W = chi_snp_flit_w(P);
    logic tx_snp_pend_any, rx_snp_all_ret;
    if (TX_SNP) begin : g_tx_snp
        logic [3:0] unused_credits;
        chi_link_tx_core #(.FLIT_W(SNP_W)) u_tx (
            .clock, .reset,
            .linkactivereq(txlinkactivereq), .linkactiveack(txlinkactiveack),
            .in_flit(xif.tx_flit[CHI_CH_SNP][SNP_W-1:0]), .in_valid(xif.tx_valid[CHI_CH_SNP]),
            .in_ready(xif.tx_ready[CHI_CH_SNP]),
            .flitpend(tx_snp_flitpend), .flitv(tx_snp_flitv), .flit(tx_snp_flit),
            .lcrdv(tx_snp_lcrdv), .credits(unused_credits));
        assign tx_snp_pend_any = xif.tx_valid[CHI_CH_SNP];
    end else begin : g_no_tx_snp
        assign xif.tx_ready[CHI_CH_SNP] = 1'b0;
        assign tx_snp_flitpend = 1'b0;
        assign tx_snp_flitv    = 1'b0;
        assign tx_snp_flit     = '0;
        assign tx_snp_pend_any = 1'b0;
        wire unused_tx_snp = tx_snp_lcrdv;
    end
    if (RX_SNP) begin : g_rx_snp
        logic [3:0] unused_outstanding;
        logic [4:0] unused_occupancy;
        logic [SNP_W-1:0] out_flit;
        chi_link_rx_core #(.FLIT_W(SNP_W), .OPC_LSB(chi_snp_opc_lsb(P)), .OPC_W(CHI_SNP_OPC_W), .DEPTH(DEPTH)) u_rx (
            .clock, .reset,
            .linkactivereq(rxlinkactivereq), .linkactiveack(rxlinkactiveack),
            .flitpend(rx_snp_flitpend), .flitv(rx_snp_flitv), .flit(rx_snp_flit),
            .lcrdv(rx_snp_lcrdv),
            .out_flit(out_flit), .out_valid(xif.rx_valid[CHI_CH_SNP]), .out_ready(xif.rx_ready[CHI_CH_SNP]),
            .outstanding(unused_outstanding), .all_returned(rx_snp_all_ret), .occupancy(unused_occupancy));
        assign xif.rx_flit[CHI_CH_SNP] = CHI_WIRE_W_MAX'(out_flit);
    end else begin : g_no_rx_snp
        assign xif.rx_valid[CHI_CH_SNP] = 1'b0;
        assign xif.rx_flit[CHI_CH_SNP]  = '0;
        assign rx_snp_lcrdv    = 1'b0;
        assign rx_snp_all_ret  = 1'b1;
        wire unused_rx_snp = &{1'b0, rx_snp_flitpend, rx_snp_flit};
    end

    // ---- DAT
    localparam int DAT_W = chi_dat_flit_w(P);
    logic tx_dat_pend_any, rx_dat_all_ret;
    if (TX_DAT) begin : g_tx_dat
        logic [3:0] unused_credits;
        chi_link_tx_core #(.FLIT_W(DAT_W)) u_tx (
            .clock, .reset,
            .linkactivereq(txlinkactivereq), .linkactiveack(txlinkactiveack),
            .in_flit(xif.tx_flit[CHI_CH_DAT][DAT_W-1:0]), .in_valid(xif.tx_valid[CHI_CH_DAT]),
            .in_ready(xif.tx_ready[CHI_CH_DAT]),
            .flitpend(tx_dat_flitpend), .flitv(tx_dat_flitv), .flit(tx_dat_flit),
            .lcrdv(tx_dat_lcrdv), .credits(unused_credits));
        assign tx_dat_pend_any = xif.tx_valid[CHI_CH_DAT];
    end else begin : g_no_tx_dat
        assign xif.tx_ready[CHI_CH_DAT] = 1'b0;
        assign tx_dat_flitpend = 1'b0;
        assign tx_dat_flitv    = 1'b0;
        assign tx_dat_flit     = '0;
        assign tx_dat_pend_any = 1'b0;
        wire unused_tx_dat = tx_dat_lcrdv;
    end
    if (RX_DAT) begin : g_rx_dat
        logic [3:0] unused_outstanding;
        logic [4:0] unused_occupancy;
        logic [DAT_W-1:0] out_flit;
        chi_link_rx_core #(.FLIT_W(DAT_W), .OPC_LSB(chi_dat_opc_lsb(P)), .OPC_W(CHI_DAT_OPC_W), .DEPTH(DEPTH)) u_rx (
            .clock, .reset,
            .linkactivereq(rxlinkactivereq), .linkactiveack(rxlinkactiveack),
            .flitpend(rx_dat_flitpend), .flitv(rx_dat_flitv), .flit(rx_dat_flit),
            .lcrdv(rx_dat_lcrdv),
            .out_flit(out_flit), .out_valid(xif.rx_valid[CHI_CH_DAT]), .out_ready(xif.rx_ready[CHI_CH_DAT]),
            .outstanding(unused_outstanding), .all_returned(rx_dat_all_ret), .occupancy(unused_occupancy));
        assign xif.rx_flit[CHI_CH_DAT] = CHI_WIRE_W_MAX'(out_flit);
    end else begin : g_no_rx_dat
        assign xif.rx_valid[CHI_CH_DAT] = 1'b0;
        assign xif.rx_flit[CHI_CH_DAT]  = '0;
        assign rx_dat_lcrdv    = 1'b0;
        assign rx_dat_all_ret  = 1'b1;
        wire unused_rx_dat = &{1'b0, rx_dat_flitpend, rx_dat_flit};
    end

    // ---- link control
    wire tx_pending = tx_req_pend_any || tx_rsp_pend_any || tx_snp_pend_any || tx_dat_pend_any;
    wire rx_all_ret = rx_req_all_ret && rx_rsp_all_ret && rx_snp_all_ret && rx_dat_all_ret;
    wire activity   = tx_req_flitv || tx_rsp_flitv || tx_snp_flitv || tx_dat_flitv ||
                      rx_req_flitv || rx_rsp_flitv || rx_snp_flitv || rx_dat_flitv;

    chi_link_ctrl_core #(.IDLE_CYCLES(IDLE_CYCLES)) u_ctrl (
        .clock, .reset,
        .up_req(xif.up_req), .tx_pending(tx_pending), .activity(activity),
        .rx_all_returned(rx_all_ret),
        .txlinkactivereq, .txlinkactiveack, .rxlinkactivereq, .rxlinkactiveack);

    // B14.7: TXSACTIVE while the protocol layer says so or a flit waits.
    always_ff @(posedge clock) begin
        if (reset) txsactive <= 1'b0;
        else       txsactive <= xif.sactive_req || tx_pending;
    end

    assign xif.tx_link    = {txlinkactivereq, txlinkactiveack};
    assign xif.rx_link    = {rxlinkactivereq, rxlinkactiveack};
    assign xif.rx_sactive = rxsactive;

    initial begin
        xif.p         = P;
        xif.has_tx[0] = TX_REQ; xif.has_tx[1] = TX_RSP; xif.has_tx[2] = TX_SNP; xif.has_tx[3] = TX_DAT;
        xif.has_rx[0] = RX_REQ; xif.has_rx[1] = RX_RSP; xif.has_rx[2] = RX_SNP; xif.has_rx[3] = RX_DAT;
    end
endmodule
