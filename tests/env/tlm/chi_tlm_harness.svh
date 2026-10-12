// TLM view harness body (design §7.1), shared by every level. The including
// file defines:
//   CHI_HARNESS     module name (what the suite's TestRunner instantiates)
//   CHI_ENV_T       the env class (a chi_test_pkg::chi_env_base)
//   CHI_EP_RN       the RN side's socket       CHI_EP_ICN_RN  its peer mirror
//   CHI_EP_SN       the SN side's socket       CHI_EP_ICN_SN  its peer mirror
// Both links are bound directly, socket to mirror, through a TLM tap that
// publishes every flit to the env's recorder. Link control is a trivial
// always-available model.
`include "fw_hdl_macros.svh"

module `CHI_HARNESS;
    import fw_hdl_pkg::*;
    import fw_proto_chi_pkg::*;
    import chi_test_pkg::*;

    class chi_env_tlm extends `CHI_ENV_T;
        fw_export #(chi_link_ctrl_if) ctrl_x[4];
        chi_rn_link_tap tap_rn;
        chi_sn_link_tap tap_sn;

        function new(string name, fw_component parent); super.new(name, parent); endfunction

        function void build();
            super.build();
            tap_rn = new("tap_rn", this, "rn");
            tap_sn = new("tap_sn", this, "sn");
            foreach (ctrl_x[i]) begin
                chi_link_ctrl_tlm m = new();
                ctrl_x[i] = new($sformatf("ctrl%0d", i), this, m);
            end
        endfunction

        function void connect();
            super.connect();
            `CHI_EP_RN.connect(tap_rn.node);
            tap_rn.icn.connect(`CHI_EP_ICN_RN);
            `CHI_EP_SN.connect(tap_sn.node);
            tap_sn.icn.connect(`CHI_EP_ICN_SN);
            tap_rn.mon.connect(fan.in);
            tap_sn.mon.connect(fan.in);
            rn_ctrl.connect(ctrl_x[0]);
            icn_rn_ctrl.connect(ctrl_x[1]);
            sn_ctrl.connect(ctrl_x[2]);
            icn_sn_ctrl.connect(ctrl_x[3]);
        endfunction
    endclass

    reg clock = 0, reset = 1;
    always #5 clock = ~clock;
    initial begin
        repeat (2) @(posedge clock);
        reset = 0;
    end

    // Reset on request (chi_test_pkg::request_reset): forget the old env so
    // wait_ready() waits for the new tree, then pulse reset.
    always @(posedge clock) begin
        if (chi_test_pkg::reset_req && !reset) begin
            chi_env_base::inst = null;
            reset <= 1'b1;
            repeat (3) @(posedge clock);
            reset <= 1'b0;
            chi_test_pkg::reset_req = 1'b0;
        end
    end

    `fw_root_begin(chi_env_tlm, u_root, clock, reset)
    `fw_root_end
endmodule
