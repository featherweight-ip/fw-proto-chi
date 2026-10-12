// L2 test harness, view `xtor` (see chi_xtor_harness.svh).
`define CHI_HARNESS   chi_l2_harness
`define CHI_ENV_T     chi_l2_env
`define CHI_EP_RN     rn.chi
`define CHI_EP_ICN_RN home.rn
`define CHI_EP_SN     sn.chi
`define CHI_EP_ICN_SN home.sn
`include "chi_xtor_harness.svh"
`undef CHI_HARNESS
`undef CHI_ENV_T
`undef CHI_EP_RN
`undef CHI_EP_ICN_RN
`undef CHI_EP_SN
`undef CHI_EP_ICN_SN
