// CHI link activation control for one component (design §6.1). IHI0050H
// B14.5, B14.6. Synthesizable; no packages.
//
// Drives this component's TXLINKACTIVEREQ (its transmit link) and
// RXLINKACTIVEACK (its receive link). Each is a four-phase handshake:
// STOP(00) -> ACTIVATE(10) -> RUN(11) -> DEACTIVATE(01) -> STOP, as REQ/ACK.
//
// Policy: the TX link comes up when asked to (up_req), when there is
// something to send, or when the remote side starts activating our RX link;
// it goes down when neither is true any more, or when the remote side
// deactivates our RX link (B14.6.1: TX follows RX in both directions).
//
// A LOCAL deactivation waits until the link has been idle -- no flit waiting
// or crossing in either direction -- for IDLE_CYCLES consecutive cycles in
// RUN. Without that hold-off, an end with nothing to send would deactivate
// the moment a peer with something to send had brought the link up; the
// peer must follow (before it has used a credit), re-activates once in STOP,
// and the two livelock. Following a REMOTE deactivation is never delayed.
//
// The banned output races of B14.6.3.4 are ruled out structurally -- each
// output may only change once the other output is already where the rule
// needs it:
//   RXACK rises only with TXREQ high      RXACK falls only with TXREQ low
//   TXREQ rises only with RXACK low       TXREQ falls only with RXACK high
// and each handshake moves only along its own four-phase cycle.
module chi_link_ctrl_core #(
    parameter int IDLE_CYCLES = 16   // >= 1
) (
    input  logic clock,
    input  logic reset,

    input  logic up_req,           // keep the link up (policy)
    input  logic tx_pending,       // a TX channel has a flit waiting
    input  logic activity,         // a flit crossed a TX or RX channel this cycle
    input  logic rx_all_returned,  // every RX channel has its credits back

    output logic txlinkactivereq,
    input  logic txlinkactiveack,
    input  logic rxlinkactivereq,
    output logic rxlinkactiveack
);
    wire tx_stop  = !txlinkactivereq && !txlinkactiveack;
    wire tx_run   =  txlinkactivereq &&  txlinkactiveack;
    wire rx_act   =  rxlinkactivereq && !rxlinkactiveack;
    wire rx_deact = !rxlinkactivereq &&  rxlinkactiveack;

    localparam int IW = $clog2(IDLE_CYCLES + 1);
    logic [IW-1:0] idle;
    wire  idle_long = (idle == IW'(IDLE_CYCLES));

    wire want_tx  = up_req || tx_pending;

    wire tx_rise  = tx_stop && !rxlinkactiveack && (want_tx || rx_act);
    wire tx_fall  = tx_run  &&  rxlinkactiveack &&
                    ((!want_tx && idle_long) || rx_deact);
    wire rx_rise  = rx_act  &&  txlinkactivereq;
    wire rx_fall  = rx_deact && !txlinkactivereq && rx_all_returned;

    // Consecutive idle cycles in RUN, saturating.
    always_ff @(posedge clock) begin
        if (reset || !tx_run || activity || tx_pending) idle <= '0;
        else if (!idle_long)                            idle <= idle + 1'b1;
    end

    always_ff @(posedge clock) begin
        if (reset) begin
            txlinkactivereq <= 1'b0;
            rxlinkactiveack <= 1'b0;
        end else begin
            if (tx_rise)      txlinkactivereq <= 1'b1;
            else if (tx_fall) txlinkactivereq <= 1'b0;
            if (rx_rise)      rxlinkactiveack <= 1'b1;
            else if (rx_fall) rxlinkactiveack <= 1'b0;
        end
    end
endmodule
