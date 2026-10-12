##################################
Types — ``chi_types_pkg``
##################################

Opcode and field encodings, the class-level flit structs, and the link
parameters. Synthesizable and fw-hdl-free. Encodings are transcribed from
IHI0050 Issue H, B13.10; the tables are cited per type.

The flit structs carry every Issue H field at its widest, so one flit type
serves every link configuration. Fields that share wire bits (ReturnNID /
StashNID / DataTarget, …) are packed unions, so each alias has its own name
and the storage is shared exactly as on the wire. Under ``FW_FORMAL`` the
enums are 2-state (:sv:macro:`CHI_LOGIC`).

Constants
=========

.. chi-localparams:: src/types/chi_types_pkg.sv

The default link configuration, ``CHI_LINK_PARAM_DEFAULT``, is NodeID 7,
Addr 48, Data 256, with no optional fields.

Declarations
============

.. autosvpackage:: chi_types_pkg
   :members:
   :undoc-members:

.. autosvsummary::
   :kinds: macro
   :files: types/chi_types_pkg.sv
