#############
API reference
#############

Generated from the SystemVerilog sources by sphinx-systemverilog. Each
``[source]`` link opens the declaration in a highlighted listing.

=========================================  ==========================================  ==================
Unit                                       Contents                                    Needs fw-hdl
=========================================  ==========================================  ==================
:sv:package:`chi_types_pkg`                encodings, flit structs, link parameters    no
:sv:package:`chi_flow_tables_pkg`          the flow tables (generated)                 no
:sv:package:`chi_coh_rules_pkg`            the coherence rules (generated)             no
:sv:package:`chi_flow_fsm_pkg`             the per-transaction flow automaton          no
:sv:package:`chi_home_plan_pkg`            the test Home's choices                     no
link cores, checkers, transactors          L0 RTL and the transactor interface         no
:sv:package:`fw_proto_chi_pkg`             L1, L2 and L3 class layer, monitoring       yes
:sv:package:`fw_proto_chi_xtor_pkg`        bridges between class layer and pins        yes
=========================================  ==========================================  ==================

.. sv:package:: fw_proto_chi_pkg

   The class layer, built on fw-hdl: the L1 channel APIs, link types and
   IMP macros (:doc:`l1`); the L2 transaction API, adapters, test Home and
   memory model, and L3's ``chi_to_mem`` (:doc:`l2`); monitoring and the flow
   checker (:doc:`monitoring`). Its members are documented on those pages.

.. toctree::
   :maxdepth: 2

   types
   l1
   l2
   monitoring
   flow
   rtl
   bridges
