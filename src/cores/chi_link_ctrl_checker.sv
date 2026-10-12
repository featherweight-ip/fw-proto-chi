// Passive checker for one COMPONENT's two handshake outputs (design §6.4):
// the banned output races of IHI0050H B14.6.3.4. Synthesizable immediate
// assertions, for sim and formal.
module chi_link_ctrl_checker (
    input logic clock,
    input logic reset,
    input logic txlinkactivereq,   // this component's output
    input logic rxlinkactiveack    // this component's output
);
    logic past_valid = 1'b0;
    logic past_reset, past_txreq, past_rxack;

    always_ff @(posedge clock) begin
        past_valid <= 1'b1;
        past_reset <= reset;
        past_txreq <= txlinkactivereq;
        past_rxack <= rxlinkactiveack;
    end

    always_ff @(posedge clock) begin
        if (past_valid && !past_reset && !reset) begin
            if (rxlinkactiveack && !past_rxack)  assert (txlinkactivereq);   // ACK up not before REQ up
            if (!rxlinkactiveack && past_rxack)  assert (!txlinkactivereq);  // ACK down not before REQ down
            if (txlinkactivereq && !past_txreq)  assert (!rxlinkactiveack);  // REQ up not before ACK down
            if (!txlinkactivereq && past_txreq)  assert (rxlinkactiveack);   // REQ down not before ACK up
        end
    end
endmodule
