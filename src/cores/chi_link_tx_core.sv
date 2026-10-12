// CHI link-layer transmitter for one channel (design §6.1). IHI0050H B14.2,
// B14.4, B14.5. Synthesizable; no packages.
//
// A ready/valid stream of wire-format flits in; FLITPEND/FLITV/FLIT out,
// L-credits in on LCRDV. One Resource Plane, no shared credits.
//
// Credit rules implemented:
//   * one flit per credit; the count is REGISTERED from LCRDV, so a credit
//     is never used in the cycle it arrives (B14.2.1.1);
//   * credits are accepted in ACTIVATE (the ACK race) but only used in RUN;
//   * in DEACTIVATE every held credit -- including any arriving late -- is
//     returned as an all-zero flit, which is LCrdReturn on every channel
//     (opcode 0, TxnID 0). Protocol flits wait for the next RUN.
// FLITPEND is held HIGH whenever the link is not in STOP (permitted by B14.4;
// FLITV is only ever asserted in RUN or DEACTIVATE).
module chi_link_tx_core #(
    parameter int FLIT_W = 64
) (
    input  logic              clock,
    input  logic              reset,

    // This direction's handshake, as seen by the transmitter.
    input  logic              linkactivereq,   // our own TXLINKACTIVEREQ
    input  logic              linkactiveack,   // TXLINKACTIVEACK from the receiver

    // Flit stream from the protocol side.
    input  logic [FLIT_W-1:0] in_flit,
    input  logic              in_valid,
    output logic              in_ready,

    // Channel pins.
    output logic              flitpend,
    output logic              flitv,
    output logic [FLIT_W-1:0] flit,
    input  logic              lcrdv,

    // Credits held (for checkers and formal).
    output logic [3:0]        credits
);
    wire run   =  linkactivereq &  linkactiveack;
    wire deact = !linkactivereq &  linkactiveack;

    assign in_ready = run && (credits != 4'd0);

    wire send = in_valid && in_ready;
    wire lret = deact && (credits != 4'd0);
    wire use_crd = send || lret;

    assign flitpend = linkactivereq || linkactiveack;

    always_ff @(posedge clock) begin
        if (reset) begin
            credits <= 4'd0;
            flitv   <= 1'b0;
            flit    <= '0;
        end else begin
            credits <= credits + {3'b0, lcrdv} - {3'b0, use_crd};
            flitv   <= use_crd;
            if (send)      flit <= in_flit;
            else if (lret) flit <= '0;
        end
    end
endmodule
