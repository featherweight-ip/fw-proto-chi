# Sphinx configuration for the fw-proto-chi documentation.
#
# Build:  make -C docs html        (or: sphinx-build -b html docs docs/_build/html)
# The SystemVerilog reference pages are generated from the sources by
# sphinx-systemverilog, which parses the whole kit once per build.

import os
import sys

_here = os.path.dirname(os.path.abspath(__file__))
_root = os.path.dirname(_here)
_src = os.path.join(_root, "src")
_pkgs = os.environ.get("IVPM_PACKAGES", os.path.join(_root, "packages"))
_fw_hdl = os.path.join(_pkgs, "fw-hdl", "src")

sys.path.insert(0, os.path.join(_here, "_ext"))

# -- Project information -----------------------------------------------------

project = "fw-proto-chi"
copyright = "2026, Featherweight-HDL"
author = "Featherweight-HDL"
release = "0.1.0"

# -- General configuration ---------------------------------------------------

extensions = [
    "myst_parser",
    "sphinx_copybutton",
    "sphinx_design",
    "sphinx.ext.graphviz",
    "sphinx_systemverilog",
    "sphinx_dv_flow",
    "chi_docs",          # _ext/: IMP-macro members, design/spec citations
]

source_suffix = {
    ".rst": "restructuredtext",
    ".md": "markdown",
}

myst_enable_extensions = [
    "colon_fence",
    "deflist",
    "fieldlist",
    "attrs_inline",
]
myst_heading_anchors = 3

exclude_patterns = [
    "_build",
    "Thumbs.db",
    ".DS_Store",
    "fw-hdl.patch",
    # Notes about the documentation tooling, not about the kit.
    "sphinx-systemverilog-features.md",
]

# -- SystemVerilog sources ---------------------------------------------------
#
# The kit is a set of packages that `include their classes, plus stand-alone
# modules and interfaces. The .svh files are not compilation units on their
# own, so the sources are listed as build units (the same roots src/flow.yaml
# exports) rather than scanned. fw-hdl is parsed too, so base classes
# (fw_component, fw_socket, fw_mirror, ...) and fw_mem_if resolve; it is not
# documented here.

sv_build_units = [
    # fw-hdl (for resolution only)
    os.path.join(_fw_hdl, "fw_clock_xtor_if.sv"),
    os.path.join(_fw_hdl, "fw_clock_period_xtor_if.sv"),
    os.path.join(_fw_hdl, "fw_hdl_pkg.sv"),
    os.path.join(_fw_hdl, "std", "fw_std_pkg.sv"),
    # types, generated tables, flow automaton and Home plan
    os.path.join(_src, "types", "chi_types_pkg.sv"),
    os.path.join(_src, "gen", "chi_flow_tables_pkg.sv"),
    os.path.join(_src, "gen", "chi_coh_rules_pkg.sv"),
    os.path.join(_src, "flow", "chi_flow_fsm_pkg.sv"),
    os.path.join(_src, "flow", "chi_home_plan_pkg.sv"),
    # class layer
    os.path.join(_src, "class", "fw_proto_chi_pkg.sv"),
    # link-layer cores and checkers
    os.path.join(_src, "cores", "chi_link_tx_core.sv"),
    os.path.join(_src, "cores", "chi_link_rx_core.sv"),
    os.path.join(_src, "cores", "chi_link_ctrl_core.sv"),
    os.path.join(_src, "cores", "chi_link_checker.sv"),
    os.path.join(_src, "cores", "chi_link_ctrl_checker.sv"),
    # signal-level transactors
    os.path.join(_src, "xtor", "chi_link_xtor_if.sv"),
    os.path.join(_src, "xtor", "chi_link_node.sv"),
    os.path.join(_src, "xtor", "chi_rn_xtor.sv"),
    os.path.join(_src, "xtor", "chi_icn_rn_xtor.sv"),
    os.path.join(_src, "xtor", "chi_sn_xtor.sv"),
    os.path.join(_src, "xtor", "chi_icn_sn_xtor.sv"),
    os.path.join(_src, "xtor", "chi_link_mon_xtor_if.sv"),
    os.path.join(_src, "xtor", "chi_link_mon_xtor.sv"),
    # class <-> transactor bridges (after the transactor interfaces)
    os.path.join(_src, "class", "fw_proto_chi_xtor_pkg.sv"),
]

sv_include_dirs = [
    os.path.join(_src, "types"),
    os.path.join(_src, "class"),
    os.path.join(_src, "xtor"),
    _fw_hdl,
    os.path.join(_fw_hdl, "std"),
]

# The sources use plain // prose with bullet lists; `auto` renders those as
# text and still honours any hand-written reST.
sv_doc_style = "auto"

sv_default_options = {"members": True, "undoc-members": True}

# The RTL structure views (instance trees) are rooted at the transactor
# wrappers, which nothing in src/ instantiates.
sv_structure_tops = [
    "chi_rn_xtor",
    "chi_icn_rn_xtor",
    "chi_sn_xtor",
    "chi_icn_sn_xtor",
    "chi_link_mon_xtor",
]

toc_object_entries_show_parents = "hide"

# -- dv-flow (the dfm targets page) -------------------------------------------

dvflow_root = _root
# Task descriptions (ours and the inherited project.dv ones) are written for
# `dfm show` as much as for Sphinx, in Markdown.
dvflow_doc_format = "markdown"
dvflow_diagram_backend = "graphviz"

graphviz_output_format = "svg"

# -- Options for HTML output -------------------------------------------------

html_theme = "furo"
html_title = "fw-proto-chi — CHI Protocol Kit"

html_theme_options = {
    "source_repository": "https://github.com/featherweight-ip/fw-proto-chi/",
    "source_branch": "main",
    "source_directory": "docs/",
}

# Untagged code blocks are plain text (ASCII diagrams); SystemVerilog blocks
# tag themselves.
highlight_language = "text"
pygments_style = "friendly"
pygments_dark_style = "monokai"

# Pygments cannot always tokenize compiler-directive backticks in the
# generated source listings.
suppress_warnings = ["misc.highlighting_failure"]
