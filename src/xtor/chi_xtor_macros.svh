`ifndef INCLUDED_CHI_XTOR_MACROS_SVH
`define INCLUDED_CHI_XTOR_MACROS_SVH

// Pin declarations, spec-named (IHI0050H B13.8): `CHI_TX_PINS(TXREQ, W)
// declares TXREQFLITPEND, TXREQFLITV, TXREQFLIT[W-1:0] (outputs) and
// TXREQLCRDV (input); `CHI_RX_PINS(RXRSP, W) the receive-side mirror.
`define CHI_TX_PINS(PFX, W) \
    output wire         PFX``FLITPEND, \
    output wire         PFX``FLITV, \
    output wire [W-1:0] PFX``FLIT, \
    input  wire         PFX``LCRDV

`define CHI_RX_PINS(PFX, W) \
    input  wire         PFX``FLITPEND, \
    input  wire         PFX``FLITV, \
    input  wire [W-1:0] PFX``FLIT, \
    output wire         PFX``LCRDV

`define CHI_LINK_PINS \
    output wire TXLINKACTIVEREQ, \
    input  wire TXLINKACTIVEACK, \
    input  wire RXLINKACTIVEREQ, \
    output wire RXLINKACTIVEACK, \
    output wire TXSACTIVE, \
    input  wire RXSACTIVE

// chi_link_node port hookups: a used channel to its pins, or an unused one
// tied off.
`define CHI_NODE_TX(ch, PFX) \
    .tx_``ch``_flitpend(PFX``FLITPEND), .tx_``ch``_flitv(PFX``FLITV), \
    .tx_``ch``_flit(PFX``FLIT), .tx_``ch``_lcrdv(PFX``LCRDV)
`define CHI_NODE_TX_OFF(ch) \
    .tx_``ch``_flitpend(), .tx_``ch``_flitv(), .tx_``ch``_flit(), .tx_``ch``_lcrdv(1'b0)
`define CHI_NODE_RX(ch, PFX) \
    .rx_``ch``_flitpend(PFX``FLITPEND), .rx_``ch``_flitv(PFX``FLITV), \
    .rx_``ch``_flit(PFX``FLIT), .rx_``ch``_lcrdv(PFX``LCRDV)
`define CHI_NODE_RX_OFF(ch) \
    .rx_``ch``_flitpend(1'b0), .rx_``ch``_flitv(1'b0), .rx_``ch``_flit('0), .rx_``ch``_lcrdv()
`define CHI_NODE_LINK \
    .txlinkactivereq(TXLINKACTIVEREQ), .txlinkactiveack(TXLINKACTIVEACK), \
    .rxlinkactivereq(RXLINKACTIVEREQ), .rxlinkactiveack(RXLINKACTIVEACK), \
    .txsactive(TXSACTIVE), .rxsactive(RXSACTIVE)

`endif /* INCLUDED_CHI_XTOR_MACROS_SVH */
