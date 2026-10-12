// Passive checker for ONE channel of ONE link direction, pins only
// (design §6.4). IHI0050H B14.1.3, B14.2, B14.4, B14.5. Synthesizable
// immediate assertions on registered history, so the same file serves sim
// and formal (SymbiYosys).
//
// Observes: the direction's LINKACTIVEREQ/ACK and the channel's FLITPEND,
// FLITV and LCRDV.
module chi_link_checker (
    input logic clock,
    input logic reset,
    input logic linkactivereq,
    input logic linkactiveack,
    input logic flitpend,
    input logic flitv,
    input logic lcrdv,
    // The checker's own credit count (credits granted, not yet used).
    output logic [4:0] credits
);
    logic       past_valid = 1'b0;
    logic       past_reset;
    logic       past_req, past_ack, past_pend;

    always_ff @(posedge clock) begin
        past_valid <= 1'b1;
        past_reset <= reset;
        past_req   <= linkactivereq;
        past_ack   <= linkactiveack;
        past_pend  <= flitpend;
        if (reset) credits <= 5'd0;
        else       credits <= credits + {4'b0, lcrdv} - {4'b0, flitv};
    end

    wire run   =  linkactivereq &&  linkactiveack;
    wire deact = !linkactivereq &&  linkactiveack;

    always_ff @(posedge clock) begin
        if (past_valid && past_reset && reset) begin
            // B14.1.3: deasserted during reset.
            assert (!flitv);
            assert (!lcrdv);
            assert (!linkactivereq);
            assert (!linkactiveack);
        end
        if (past_valid && !past_reset && !reset) begin
            // B14.4: FLITV only when FLITPEND was high the cycle before.
            if (flitv) assert (past_pend);
            // B14.5: flits only in RUN or DEACTIVATE.
            if (flitv) assert (run || deact);
            // B14.5: credits only once ACK is high (RUN, or the first cycles
            // of DEACTIVATE).
            if (lcrdv) assert (linkactiveack);
            // B14.2.1.1: a flit needs a credit granted in an EARLIER cycle;
            // at most 15 credits outstanding.
            if (flitv) assert (credits != 5'd0);
            assert (credits <= 5'd15);
            // B14.5: four-phase REQ/ACK.
            if (linkactivereq && !past_req) assert (!past_ack);   // REQ rises from STOP
            if (!linkactivereq && past_req) assert (past_ack);    // REQ falls from RUN
            if (linkactiveack && !past_ack) assert (past_req);    // ACK rises from ACT
            if (!linkactiveack && past_ack) assert (!past_req);   // ACK falls from DEACT
            // B14.5: DEACTIVATE -> STOP only with every credit returned.
            if (!linkactiveack && past_ack) assert (credits == 5'd0);
        end
    end
endmodule
