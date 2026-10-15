// L2 RN-F test harness, view `xtor` (see chi_xtor_harness.svh).
`define CHI_HARNESS   chi_l2_rnf_harness
`define CHI_ENV_T     chi_l2_rnf_env
`define CHI_EP_RN     rn.chi
`define CHI_EP_ICN_RN icn_rn.chi
`define CHI_EP_SN     sn.chi
`define CHI_EP_ICN_SN icn_sn.chi
`include "chi_xtor_harness.svh"
`undef CHI_HARNESS
`undef CHI_ENV_T
`undef CHI_EP_RN
`undef CHI_EP_ICN_RN
`undef CHI_EP_SN
`undef CHI_EP_ICN_SN
