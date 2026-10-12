// The bridges reference the transactor interface (chi_link_xtor_if), so they
// live in their own package, compiled after it (export `xtor-class`).
package fw_proto_chi_xtor_pkg;
    import fw_hdl_pkg::*;
    import chi_types_pkg::*;
    import fw_proto_chi_pkg::*;

    `include "chi_xtor_bridges.svh"
endpackage
