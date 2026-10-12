// Back-to-back formal harness for the CHI link layer (design §7.3, F1).
//
//   component A                          component B
//   ctrl_a  --TXLINKACTIVEREQ-->  ...  -->  ctrl_b (its RX link)
//   tx_ab   --FLITPEND/FLITV/FLIT-->      rx_ab   --> out stream (free ready)
//           <--------LCRDV-------
//   rx_ba   <--FLITPEND/FLITV/FLIT--      tx_ba   <-- in stream (free)
//
// One channel per direction, small flits. Everything at the boundary is
// free: both components' up_req, both input streams (under the ready/valid
// rule: held until accepted), both output readies. A single reset at the
// start. The pin checkers and the component checkers are attached; the
// harness adds the L1 contract (integrity and order, per direction) and
// credit conservation. See PROPERTIES.md.
module chi_link_fv #(
    parameter int FLIT_W  = 6,
    parameter int OPC_LSB = 0,
    parameter int OPC_W   = 2,
    parameter int DEPTH   = 2
) (
    input logic              clock,
    input logic              reset,
    input logic              up_a,
    input logic              up_b,
    input logic [FLIT_W-1:0] in_ab_flit,
    input logic              in_ab_valid,
    input logic              out_ab_ready,
    input logic [FLIT_W-1:0] in_ba_flit,
    input logic              in_ba_valid,
    input logic              out_ba_ready
);
    // ---- handshake wires
    logic a_txreq, a_rxack, b_txreq, b_rxack;
    // A's TX link is B's RX link: A drives REQ, B drives ACK.
    wire ab_req = a_txreq, ab_ack = b_rxack;
    wire ba_req = b_txreq, ba_ack = a_rxack;

    // ---- A -> B channel
    logic              ab_pend, ab_v, ab_crd;
    logic [FLIT_W-1:0] ab_flit, out_ab_flit;
    logic              in_ab_ready, out_ab_valid, ab_all_ret;
    logic [3:0]        ab_tx_crd, ab_rx_out;
    logic [4:0]        ab_occ;

    chi_link_tx_core #(.FLIT_W(FLIT_W)) u_tx_ab (
        .clock, .reset,
        .linkactivereq(ab_req), .linkactiveack(ab_ack),
        .in_flit(in_ab_flit), .in_valid(in_ab_valid), .in_ready(in_ab_ready),
        .flitpend(ab_pend), .flitv(ab_v), .flit(ab_flit), .lcrdv(ab_crd),
        .credits(ab_tx_crd));

    chi_link_rx_core #(.FLIT_W(FLIT_W), .OPC_LSB(OPC_LSB), .OPC_W(OPC_W), .DEPTH(DEPTH)) u_rx_ab (
        .clock, .reset,
        .linkactivereq(ab_req), .linkactiveack(ab_ack),
        .flitpend(ab_pend), .flitv(ab_v), .flit(ab_flit), .lcrdv(ab_crd),
        .out_flit(out_ab_flit), .out_valid(out_ab_valid), .out_ready(out_ab_ready),
        .outstanding(ab_rx_out), .all_returned(ab_all_ret), .occupancy(ab_occ));

    // ---- B -> A channel
    logic              ba_pend, ba_v, ba_crd;
    logic [FLIT_W-1:0] ba_flit, out_ba_flit;
    logic              in_ba_ready, out_ba_valid, ba_all_ret;
    logic [3:0]        ba_tx_crd, ba_rx_out;
    logic [4:0]        ba_occ;

    chi_link_tx_core #(.FLIT_W(FLIT_W)) u_tx_ba (
        .clock, .reset,
        .linkactivereq(ba_req), .linkactiveack(ba_ack),
        .in_flit(in_ba_flit), .in_valid(in_ba_valid), .in_ready(in_ba_ready),
        .flitpend(ba_pend), .flitv(ba_v), .flit(ba_flit), .lcrdv(ba_crd),
        .credits(ba_tx_crd));

    chi_link_rx_core #(.FLIT_W(FLIT_W), .OPC_LSB(OPC_LSB), .OPC_W(OPC_W), .DEPTH(DEPTH)) u_rx_ba (
        .clock, .reset,
        .linkactivereq(ba_req), .linkactiveack(ba_ack),
        .flitpend(ba_pend), .flitv(ba_v), .flit(ba_flit), .lcrdv(ba_crd),
        .out_flit(out_ba_flit), .out_valid(out_ba_valid), .out_ready(out_ba_ready),
        .outstanding(ba_rx_out), .all_returned(ba_all_ret), .occupancy(ba_occ));

    // ---- control, one per component
    chi_link_ctrl_core #(.IDLE_CYCLES(2)) u_ctrl_a (
        .clock, .reset,
        .up_req(up_a), .tx_pending(in_ab_valid), .activity(ab_v || ba_v),
        .rx_all_returned(ba_all_ret),
        .txlinkactivereq(a_txreq), .txlinkactiveack(ab_ack),
        .rxlinkactivereq(ba_req), .rxlinkactiveack(a_rxack));

    chi_link_ctrl_core #(.IDLE_CYCLES(2)) u_ctrl_b (
        .clock, .reset,
        .up_req(up_b), .tx_pending(in_ba_valid), .activity(ab_v || ba_v),
        .rx_all_returned(ab_all_ret),
        .txlinkactivereq(b_txreq), .txlinkactiveack(ba_ack),
        .rxlinkactivereq(ab_req), .rxlinkactiveack(b_rxack));

    // ---- pin and component checkers
    logic [4:0] chk_ab_crd, chk_ba_crd;
    chi_link_checker u_chk_ab (.clock, .reset,
        .linkactivereq(ab_req), .linkactiveack(ab_ack),
        .flitpend(ab_pend), .flitv(ab_v), .lcrdv(ab_crd), .credits(chk_ab_crd));
    chi_link_checker u_chk_ba (.clock, .reset,
        .linkactivereq(ba_req), .linkactiveack(ba_ack),
        .flitpend(ba_pend), .flitv(ba_v), .lcrdv(ba_crd), .credits(chk_ba_crd));
    chi_link_ctrl_checker u_cchk_a (.clock, .reset,
        .txlinkactivereq(a_txreq), .rxlinkactiveack(a_rxack));
    chi_link_ctrl_checker u_cchk_b (.clock, .reset,
        .txlinkactivereq(b_txreq), .rxlinkactiveack(b_rxack));

`ifdef FORMAL
    // ---- preamble: one reset, then run
    logic f_past_valid = 1'b0;
    always @(posedge clock) f_past_valid <= 1'b1;
    always @(*) if (!f_past_valid) assume (reset);
    always @(posedge clock) if (f_past_valid) assume (!reset);

    // ---- input streams: held until accepted; never an LCrdReturn
    logic             p_ab_valid, p_ab_ready, p_ba_valid, p_ba_ready;
    logic [FLIT_W-1:0] p_ab_flit, p_ba_flit;
    always @(posedge clock) begin
        p_ab_valid <= in_ab_valid; p_ab_ready <= in_ab_ready; p_ab_flit <= in_ab_flit;
        p_ba_valid <= in_ba_valid; p_ba_ready <= in_ba_ready; p_ba_flit <= in_ba_flit;
    end
    always @(*) begin
        if (in_ab_valid) assume (in_ab_flit[OPC_LSB +: OPC_W] != '0);
        if (in_ba_valid) assume (in_ba_flit[OPC_LSB +: OPC_W] != '0);
    end
    always @(posedge clock) if (f_past_valid && !reset) begin
        if (p_ab_valid && !p_ab_ready) assume (in_ab_valid && in_ab_flit == p_ab_flit);
        if (p_ba_valid && !p_ba_ready) assume (in_ba_valid && in_ba_flit == p_ba_flit);
    end

    // ---- credit conservation, per direction: every credit the receiver has
    // promised is either held by the transmitter, on the LCRDV wire, or
    // spent on the flit on the FLITV wire. And promises never exceed space.
    always @(*) if (f_past_valid && !reset) begin
        assert ({1'b0, ab_rx_out} == {1'b0, ab_tx_crd} + 5'(ab_crd) + 5'(ab_v));
        assert ({1'b0, ba_rx_out} == {1'b0, ba_tx_crd} + 5'(ba_crd) + 5'(ba_v));
        assert (32'(ab_occ) + 32'(ab_rx_out) <= DEPTH);
        assert (32'(ba_occ) + 32'(ba_rx_out) <= DEPTH);
        assert (chk_ab_crd == {1'b0, ab_tx_crd} + ab_v);
        assert (chk_ba_crd == {1'b0, ba_tx_crd} + ba_v);
    end

    // ---- L1 contract, per direction (fw-proto-wb row 7, per channel): the
    // k-th flit accepted at the input is the k-th flit delivered at the
    // output, for an arbitrary k.
    localparam int CW = 5;
    (* anyconst *) logic [CW-1:0] f_k;
    logic [CW-1:0]     n_in_ab, n_out_ab, n_in_ba, n_out_ba;
    logic [FLIT_W-1:0] k_ab, k_ba;
    logic              have_ab, have_ba;
    wire acc_ab = in_ab_valid && in_ab_ready;
    wire dlv_ab = out_ab_valid && out_ab_ready;
    wire acc_ba = in_ba_valid && in_ba_ready;
    wire dlv_ba = out_ba_valid && out_ba_ready;
    // a protocol flit on the wire (an LCrdReturn also raises FLITV)
    wire [4:0] ab_v_proto = {4'b0, ab_v && ab_flit[OPC_LSB +: OPC_W] != '0};
    wire [4:0] ba_v_proto = {4'b0, ba_v && ba_flit[OPC_LSB +: OPC_W] != '0};

    always @(posedge clock) begin
        if (reset) begin
            n_in_ab <= '0; n_out_ab <= '0; have_ab <= 1'b0;
            n_in_ba <= '0; n_out_ba <= '0; have_ba <= 1'b0;
        end else begin
            if (acc_ab) begin
                n_in_ab <= n_in_ab + 1'b1;
                if (n_in_ab == f_k) begin k_ab <= in_ab_flit; have_ab <= 1'b1; end
            end
            if (dlv_ab) n_out_ab <= n_out_ab + 1'b1;
            if (acc_ba) begin
                n_in_ba <= n_in_ba + 1'b1;
                if (n_in_ba == f_k) begin k_ba <= in_ba_flit; have_ba <= 1'b1; end
            end
            if (dlv_ba) n_out_ba <= n_out_ba + 1'b1;
        end
    end

    always @(*) if (f_past_valid && !reset) begin
        // never more out than in, never more in flight than the pipe holds
        assert (n_out_ab <= n_in_ab);
        assert (n_out_ba <= n_in_ba);
        assert (n_in_ab - n_out_ab == ab_occ + ab_v_proto);
        assert (n_in_ba - n_out_ba == ba_occ + ba_v_proto);
`ifndef FV_CONTROL_ONLY
        // Data integrity is proven by BMC only: an inductive proof needs an
        // invariant over the receive buffer's contents (PROPERTIES.md).
        if (dlv_ab && n_out_ab == f_k) assert (have_ab && out_ab_flit == k_ab);
        if (dlv_ba && n_out_ba == f_k) assert (have_ba && out_ba_flit == k_ba);
`endif
        // no wrap of the bounded counters inside the proof depth
        assume (n_in_ab != {CW{1'b1}});
        assume (n_in_ba != {CW{1'b1}});
    end

    // ---- reachability
    wire ab_run = ab_req && ab_ack, ba_run = ba_req && ba_ack;
    logic seen_run, seen_stop_after_run;
    always @(posedge clock) begin
        if (reset) begin seen_run <= 1'b0; seen_stop_after_run <= 1'b0; end
        else begin
            if (ab_run && ba_run) seen_run <= 1'b1;
            if (seen_run && !ab_req && !ab_ack && !ba_req && !ba_ack) seen_stop_after_run <= 1'b1;
        end
    end
    always @(posedge clock) if (f_past_valid && !reset) begin
        cover (ab_run && ba_run);                         // both links up
        cover (dlv_ab && dlv_ba);                         // traffic both ways
        cover (dlv_ab && n_out_ab == 5'd3);               // a stream of flits
        cover (ab_v && ab_flit[OPC_LSB +: OPC_W] == '0);  // an LCrdReturn
        cover (seen_stop_after_run);                      // full deactivation
        cover (seen_stop_after_run && ab_run && ba_run);  // and back up
    end

`ifdef FV_RATE
    // Credit sizing (credit_sizing.sh): can the A->B channel sustain one
    // protocol flit per cycle for RATE_RUN consecutive cycles? With DEPTH
    // credits banked, the first DEPTH flits always go back to back; beyond
    // that, full rate needs DEPTH >= the credit round-trip time.
    localparam int RATE_RUN = 12;
    logic [4:0] f_run_len;
    always @(posedge clock) begin
        if (reset || !ab_v_proto[0]) f_run_len <= '0;
        else if (f_run_len != 5'd31)  f_run_len <= f_run_len + 1'b1;
    end
    always @(posedge clock) if (f_past_valid && !reset)
        cover (f_run_len == 5'(RATE_RUN));
`endif
`endif
endmodule
