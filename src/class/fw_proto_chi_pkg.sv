// fw-proto-chi class layer (design §5): the L1 channel APIs and link types,
// link configuration, scripted L1 endpoints and the wire packing; plus, in
// fw_proto_chi_xtor_pkg, the bridges to the signal-level transactors. Built on fw-hdl
// (fw_hdl_pkg, which provides fw_socket/fw_mirror).
`include "chi_proto_macros.svh"
`include "fw_std_macros.svh"

package fw_proto_chi_pkg;
    import fw_hdl_pkg::*;
    import fw_std_pkg::*;
    import chi_types_pkg::*;
    import chi_flow_tables_pkg::*;
    import chi_coh_rules_pkg::*;
    import chi_flow_fsm_pkg::*;
    import chi_home_plan_pkg::*;

    `include "chi_l1_if.svh"
    `include "chi_link_ctrl_if.svh"
    `include "chi_link_cfg.svh"
    `include "chi_l1_inbox.svh"
    `include "chi_l1_endpoints.svh"
    `include "chi_wire.svh"
    `include "chi_mon.svh"
    // L2
    `include "chi_xact.svh"
    `include "chi_rn_adapter.svh"
    `include "chi_rnf_adapter.svh"
    `include "chi_snp_default.svh"
    `include "chi_sn_adapter.svh"
    `include "chi_test_home.svh"
    `include "chi_flow_check.svh"
    // L3
    `include "chi_to_mem.svh"
endpackage

