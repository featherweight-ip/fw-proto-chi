// The class-facing side of chi_link_mon_xtor: a queue of observed wire
// flits. Unparameterized, like chi_link_xtor_if.
interface chi_link_mon_xtor_if (
    input logic clock,
    input logic reset
);
    import chi_types_pkg::*;

    // Read by the class side, through the virtual interface, which lint
    // cannot see.
    /* verilator lint_off UNUSEDSIGNAL */
    chi_link_param_t p;
    /* verilator lint_on UNUSEDSIGNAL */
    string           link;
    wire             unused_clk_rst = clock ^ reset;

    // The observed flits, in a ring of fixed arrays: Verilator 5.052 cannot
    // schedule on a queue reached through a virtual interface. The bridge
    // drains the ring without consuming time, so it never holds more than a
    // few cycles of traffic.
    localparam int RING = 1024;
    localparam int RW   = $clog2(RING);
    bit                        down_r[RING];
    chi_channel_e              ch_r[RING];
    logic [CHI_WIRE_W_MAX-1:0] flit_r[RING];
    time                       t_r[RING];
    int unsigned               n_push, n_pop;

    function automatic void push(bit down, chi_channel_e ch, logic [CHI_WIRE_W_MAX-1:0] flit);
        logic [RW-1:0] i = RW'(n_push % RING);
        if (n_push - n_pop >= RING)
            $fatal(1, "chi_link_mon_xtor_if (%s): observation ring overflow", link);
        down_r[i] = down;
        ch_r[i]   = ch;
        flit_r[i] = flit;
        t_r[i]    = $time;
        n_push++;
    endfunction

    task automatic pop(output bit down, output chi_channel_e ch,
                       output logic [CHI_WIRE_W_MAX-1:0] flit, output time t);
        logic [RW-1:0] i;
        wait (n_push != n_pop);
        i    = RW'(n_pop % RING);
        down = down_r[i];
        ch   = ch_r[i];
        flit = flit_r[i];
        t    = t_r[i];
        n_pop++;
    endtask
endinterface
