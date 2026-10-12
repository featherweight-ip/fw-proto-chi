// The class-facing side of every CHI link transactor (design §6.2).
//
// ONE interface type for all four wrappers, and UNPARAMETERIZED: flits cross
// it in wire format at the widest width any configuration needs, and the
// wrapper records its own parameters in `p`. So a bridge's virtual interface
// type never varies with the link configuration, and the bridge builds its
// chi_link_cfg from `p` rather than being told it separately.
//
// Per channel (indexed by chi_channel_e): a TX stream into the node's
// transmit core and an RX stream out of its receive core. send()/recv()
// move one flit, blocking, one per cycle at best. Stream signals are driven
// and sampled at the falling edge, so there is no race with the cores'
// rising-edge registers; a transfer happens at the rising edge in between.
interface chi_link_xtor_if (
    input logic clock,
    input logic reset
);
    import chi_types_pkg::*;

    typedef logic [CHI_WIRE_W_MAX-1:0] wire_flit_t;

    // Several members are read only by the class side, through the virtual
    // interface, which lint cannot see.
    /* verilator lint_off UNUSEDSIGNAL */

    // Set by the wrapper at time 0.
    chi_link_param_t p;
    bit              has_tx[4];
    bit              has_rx[4];

    // Streams (wrapper's node drives *_ready on TX and *_flit/*_valid on RX).
    wire_flit_t tx_flit[4];
    logic       tx_valid[4];
    logic       tx_ready[4];
    wire_flit_t rx_flit[4];
    logic       rx_valid[4];
    logic       rx_ready[4];

    // Link policy and status.
    logic       up_req      = 1'b1;   // bring the link up after reset and keep it up
    logic       sactive_req = 1'b0;   // TXSACTIVE request from the protocol layer
    logic [1:0] tx_link;              // {TXLINKACTIVEREQ, TXLINKACTIVEACK}
    logic [1:0] rx_link;              // {RXLINKACTIVEREQ, RXLINKACTIVEACK}
    logic       rx_sactive;

    bit         tx_busy[4];
    bit         rx_busy[4];
    /* verilator lint_on UNUSEDSIGNAL */

    initial begin
        for (int i = 0; i < 4; i++) begin
            tx_valid[i] = 1'b0;
            rx_ready[i] = 1'b0;
        end
    end

    // A reset can cut a send()/recv() off mid-transfer (fw_root kills the
    // class tree that was calling it): drop the stream handshakes and free
    // the channels.
    always @(posedge clock) begin
        if (reset) begin
            for (int i = 0; i < 4; i++) begin
                tx_valid[i] <= 1'b0;
                rx_ready[i] <= 1'b0;
                tx_busy[i]  <= 1'b0;
                rx_busy[i]  <= 1'b0;
            end
        end
    end

    // Send one wire-format flit on TX channel `ch`; returns once the transmit
    // core has taken it. Callers on the same channel are serialized.
    task automatic send(input chi_channel_e ch, input wire_flit_t f);
        @(negedge clock);
        while (tx_busy[ch]) @(negedge clock);
        tx_busy[ch]  = 1'b1;
        tx_flit[ch]  = f;
        tx_valid[ch] = 1'b1;
        while (!tx_ready[ch]) @(negedge clock);
        @(posedge clock);
        tx_valid[ch] <= 1'b0;
        tx_busy[ch]  = 1'b0;
    endtask

    // Receive the next wire-format flit from RX channel `ch`.
    task automatic recv(input chi_channel_e ch, output wire_flit_t f);
        @(negedge clock);
        while (rx_busy[ch]) @(negedge clock);
        rx_busy[ch] = 1'b1;
        while (!rx_valid[ch]) @(negedge clock);
        f            = rx_flit[ch];
        rx_ready[ch] = 1'b1;
        @(posedge clock);
        rx_ready[ch] <= 1'b0;
        rx_busy[ch]  = 1'b0;
    endtask

    function automatic bit link_run();
        return tx_link == 2'b11 && rx_link == 2'b11;
    endfunction

    function automatic bit link_stop();
        return tx_link == 2'b00 && rx_link == 2'b00;
    endfunction
endinterface
