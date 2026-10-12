// CHI link-layer receiver for one channel (design §6.1). IHI0050H B14.2,
// B14.5. Synthesizable; no packages.
//
// FLITV/FLIT in, LCRDV out; a ready/valid stream of wire-format protocol
// flits out. Credits are issued only against buffer space that is free and
// not already promised: occupancy + outstanding credits <= DEPTH always, so
// the buffer can never overflow (the Receiver's guarantee, B14.2.1.1).
//
//   * credits are issued only in RUN, at most one per cycle, at most 15
//     outstanding;
//   * flits are accepted in RUN and DEACTIVATE;
//   * an LCrdReturn (opcode field zero) returns its credit and is dropped;
//   * all_returned (no credit outstanding) gates the move to STOP.
module chi_link_rx_core #(
    parameter int FLIT_W  = 64,
    parameter int OPC_LSB = 0,     // opcode field position in the wire flit
    parameter int OPC_W   = 4,
    parameter int DEPTH   = 4      // buffer entries = max credits, 1..15
) (
    input  logic              clock,
    input  logic              reset,

    // This direction's handshake, as seen by the receiver.
    input  logic              linkactivereq,   // RXLINKACTIVEREQ from the transmitter
    input  logic              linkactiveack,   // our own RXLINKACTIVEACK

    // Channel pins.
    input  logic              flitpend,        // advisory; unused
    input  logic              flitv,
    input  logic [FLIT_W-1:0] flit,
    output logic              lcrdv,

    // Flit stream to the protocol side.
    output logic [FLIT_W-1:0] out_flit,
    output logic              out_valid,
    input  logic              out_ready,

    // Credit state (for the control core, checkers and formal).
    output logic [3:0]        outstanding,
    output logic              all_returned,
    output logic [4:0]        occupancy
);
    localparam int AW = (DEPTH <= 2) ? 1 : $clog2(DEPTH);

    logic [FLIT_W-1:0] mem [DEPTH];
    logic [AW-1:0]     rd_ptr, wr_ptr;
    logic [4:0]        count;

    wire run = linkactivereq && linkactiveack;

    wire is_lcrd = (flit[OPC_LSB +: OPC_W] == '0);
    wire push    = flitv && !is_lcrd;
    wire pop     = out_valid && out_ready;

    // Promise a slot only if one is free after everything already promised.
    wire give = run && ((count + {1'b0, outstanding}) < 5'(DEPTH)) &&
                (outstanding != 4'd15);

    assign out_valid    = (count != 5'd0);
    assign out_flit     = mem[rd_ptr];
    assign all_returned = (outstanding == 4'd0);
    assign occupancy    = count;

    function automatic logic [AW-1:0] inc(logic [AW-1:0] p);
        return (p == AW'(DEPTH - 1)) ? '0 : p + 1'b1;
    endfunction

    always_ff @(posedge clock) begin
        if (reset) begin
            lcrdv       <= 1'b0;
            outstanding <= 4'd0;
            rd_ptr      <= '0;
            wr_ptr      <= '0;
            count       <= 5'd0;
        end else begin
            lcrdv       <= give;
            outstanding <= outstanding + {3'b0, give} - {3'b0, flitv};
            if (push) begin
                mem[wr_ptr] <= flit;
                wr_ptr      <= inc(wr_ptr);
            end
            if (pop) rd_ptr <= inc(rd_ptr);
            count <= count + {4'b0, push} - {4'b0, pop};
        end
    end

    wire unused_ok = flitpend;
endmodule
