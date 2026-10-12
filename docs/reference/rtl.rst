################################
Link layer and transactors (RTL)
################################

See :doc:`/guide/transactors`. Everything on this page is fw-hdl-free; the
cores and checkers use no packages at all.

Link-layer cores
================

.. autosvmodule:: chi_link_tx_core
   :show-used-by:

.. autosvmodule:: chi_link_rx_core
   :show-used-by:

.. autosvmodule:: chi_link_ctrl_core
   :show-used-by:

Pin checkers
============

.. autosvmodule:: chi_link_checker
.. autosvmodule:: chi_link_ctrl_checker

Transactors
===========

.. autosvmodule:: chi_rn_xtor
   :show-instances:

.. autosvmodule:: chi_icn_rn_xtor
.. autosvmodule:: chi_sn_xtor
.. autosvmodule:: chi_icn_sn_xtor

.. autosvmodule:: chi_link_node
   :show-instances:
   :show-parameters-used:

.. autosvmodule:: chi_link_xtor_if

Pin monitor
-----------

.. autosvmodule:: chi_link_mon_xtor
.. autosvmodule:: chi_link_mon_xtor_if

Pin macros
==========

.. autosvsummary::
   :kinds: macro
   :files: xtor/chi_xtor_macros.svh
   :exclude: INCLUDED_CHI_XTOR_MACROS_SVH
