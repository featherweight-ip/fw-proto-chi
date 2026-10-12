// Link control (design §5.4): the one window L1 users get onto L0 state.
// One handle per link END (a node's view of its TX and RX links).
//
// set_up(1) asks the end to bring its TX link up and keep it up; set_up(0)
// lets it go down when idle. Independent of that, an end with a flit to send
// brings its link up, and an end follows the remote side's activation and
// deactivation (B14.6.1) -- so traffic never needs set_up() to flow.
interface class chi_link_ctrl_if;
    pure virtual function void set_up(bit up);
    // {TXLINKACTIVEREQ, TXLINKACTIVEACK, RXLINKACTIVEREQ, RXLINKACTIVEACK}
    pure virtual function logic [3:0] state();
    pure virtual task wait_run();    // both directions in RUN
    pure virtual task wait_stop();   // both directions in STOP
endclass

// The TLM view's link: there is no L0, so a link is in RUN while asked to be
// up and in STOP otherwise. Flits cross a TLM bind regardless.
class chi_link_ctrl_tlm implements chi_link_ctrl_if;
    bit up = 1;
    virtual function void set_up(bit up); this.up = up; endfunction
    virtual function logic [3:0] state(); return up ? 4'b1111 : 4'b0000; endfunction
    virtual task wait_run();  wait (up);  endtask
    virtual task wait_stop(); wait (!up); endtask
endclass
