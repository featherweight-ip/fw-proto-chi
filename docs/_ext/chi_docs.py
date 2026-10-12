"""Local Sphinx tweaks for the fw-proto-chi docs.

Three things the sources need that sphinx-systemverilog does not do on its
own (see ../sphinx-systemverilog-features.md for the general versions):

* IMP macros (`FW_CHI_*_IMP, `FW_MEM_IMP, ...) expand to a nested
  ``NAME_imp_t`` class plus a member ``NAME``. The nested class is plumbing,
  so it is hidden; the member is kept and described as the API it provides.
* ``local`` members are implementation detail and are hidden.
* Section banners (``// ---- title ----`` or a title between two dash rules)
  head a group of declarations; they are not part of the next one's
  description, so they are dropped from it.
* A typedef renders as its name only. The enum values and struct/union
  fields are the point of a types package, so each typedef gets its
  definition from the source, in a collapsed dropdown.
* Package localparams are not indexed by sphinx-systemverilog 0.6.1, so
  the ``chi-localparams`` directive lists them from a source file.
* Doc comments cite the design document as ``design §5.1`` and the
  specification as ``IHI0050H B14.2``. The first becomes a link to that
  section of fw-proto-chi-design.md; the second is marked up as a citation.
"""

from __future__ import annotations

import os
import re

from docutils import nodes
from docutils.statemachine import StringList
from sphinx.util.docutils import SphinxDirective

_HERE = os.path.dirname(os.path.abspath(__file__))
_DESIGN = os.path.join(os.path.dirname(_HERE), "fw-proto-chi-design.md")

# What each IMP macro stamps: (role sentence, inbound methods).
_IMP_MACROS = {
    "FW_CHI_RN_SOCKET_IMP": ("RN link socket (RN side): calls :sv:class:`chi_rn_tx_if`, "
                             "provides :sv:class:`chi_rn_rx_if`", "rsp, dat, snp"),
    "FW_CHI_RN_MIRROR_IMP": ("RN link mirror (interconnect side): calls :sv:class:`chi_rn_rx_if`, "
                             "provides :sv:class:`chi_rn_tx_if`", "req, rsp, dat"),
    "FW_CHI_SN_SOCKET_IMP": ("SN link socket (SN side): calls :sv:class:`chi_sn_tx_if`, "
                             "provides :sv:class:`chi_sn_rx_if`", "req, dat"),
    "FW_CHI_SN_MIRROR_IMP": ("SN link mirror (interconnect side): calls :sv:class:`chi_sn_rx_if`, "
                             "provides :sv:class:`chi_sn_tx_if`", "rsp, dat"),
    "FW_CHI_XACT_IMP": ("export providing :sv:class:`chi_xact_if`", "xact"),
    "FW_MEM_IMP": ("export providing fw-hdl's ``fw_mem_if``", "write, read", "fw-hdl"),
}

_SECTION_RE = re.compile(r"^(#{2,4})\s+(\d+(?:\.\d+)?)\.?\s+(.*)$")


def _design_sections() -> dict[str, str]:
    """Map '5.1' -> the HTML id of that heading in the design doc (docutils
    makes section ids from the heading text, dropping the leading number)."""
    from docutils.nodes import make_id

    out: dict[str, str] = {}
    try:
        with open(_DESIGN, encoding="utf-8") as fp:
            for line in fp:
                m = _SECTION_RE.match(line.rstrip())
                if m:
                    out[m.group(2)] = make_id(m.group(3).replace("`", ""))
    except OSError:
        pass
    return out


_SECTIONS: dict[str, str] = {}

# "design §5.1", "design §3.3, §5.1", "(§9 F3)" inside a design citation.
_DESIGN_REF = re.compile(r"design (§[\d.]+(?:(?:, | and |-)§?[\d.]+)*)")
_ONE_SECTION = re.compile(r"§(\d+(?:\.\d+)?)")
_SPEC_REF = re.compile(r"\bIHI0050H? (B\d+(?:\.\d+)*|C\d+(?:\.\d+)*)")


def _link_design(m: re.Match, prefix: str) -> str:
    def one(s: re.Match) -> str:
        num = s.group(1)
        slug = _SECTIONS.get(num) or _SECTIONS.get(num.split(".")[0])
        if not slug:
            return s.group(0)
        return f"`§{num} <{prefix}fw-proto-chi-design.html#{slug}>`__"
    return "design " + _ONE_SECTION.sub(one, m.group(1))


_RULE = re.compile(r"^\s*-{4,}\s*$")
_BANNER = re.compile(r"^\s*-{2,}\s+.*?\s+-{3,}\s*$")


def _strip_banners(raw: str) -> str | None:
    """The comment without its section banners, or None if it had none."""
    lines = raw.split("\n")
    out: list[str] = []
    changed = False
    i = 0
    while i < len(lines):
        ln = lines[i]
        if _BANNER.match(ln):
            changed = True
            i += 1
            continue
        if _RULE.match(ln):
            changed = True
            # rule / title / rule: drop all three
            if i + 2 < len(lines) and _RULE.match(lines[i + 2]):
                i += 3
            else:
                i += 1
            continue
        out.append(ln)
        i += 1
    if not changed:
        return None
    return "\n".join(out).strip("\n")


def _reparse(obj) -> list[str] | None:
    raw = getattr(obj, "raw_doc", None)
    if not raw:
        return None
    stripped = _strip_banners(raw)
    if stripped is None:
        return None
    from sphinx_systemverilog.docparse import get_parser_for
    parser = get_parser_for(getattr(obj, "doc_style", None) or "auto", stripped)
    return list(parser.parse(stripped).as_rst())


_TYPEDEF_START = re.compile(r"^\s*typedef\b")


def _typedef_source(obj) -> list[str] | None:
    """The full typedef declaration around obj's location, dedented."""
    loc = getattr(obj, "location", None)
    if loc is None or not getattr(loc, "file", None):
        return None
    try:
        with open(loc.file, encoding="utf-8") as fp:
            src = fp.read().split("\n")
    except OSError:
        return None
    end = loc.line - 1
    if end >= len(src):
        return None
    start = end
    while start > 0 and not _TYPEDEF_START.match(src[start]):
        start -= 1
    if not _TYPEDEF_START.match(src[start]) or end - start > 200:
        return None
    body = src[start:end + 1]
    indent = min(len(l) - len(l.lstrip()) for l in body if l.strip())
    return [l[indent:] for l in body]


def _process_doc(app, kind, name, obj, options, lines):
    reparsed = _reparse(obj)
    if reparsed is not None:
        lines = reparsed
    from_macros = getattr(obj, "from_macros", ()) or ()
    if kind == "property" and from_macros:
        for mac in from_macros:
            if mac in _IMP_MACROS:
                role, methods, *ext = _IMP_MACROS[mac]
                n = obj.name
                inbound = ", ".join(f"``{n}_{m}``" for m in methods.split(", "))
                # fw-hdl's own macros are not documented here: no link.
                macro = f"``{mac}``" if ext else f":sv:macro:`{mac}`"
                return [
                    f"The {role}. Declared by the {macro} macro; "
                    f"inbound calls land on this class's {inbound}.",
                    "",
                ] + list(lines)
    if kind == "typedef":
        body = _typedef_source(obj)
        if body and len(body) <= 3:
            # Short: show it inline.
            body = [re.sub(r"\s*//.*$", "", l) for l in body]
            lines = list(lines) + ["", ".. code-block:: systemverilog", ""]
            lines += ["   " + l if l.strip() else "" for l in body]
            lines.append("")
        elif body:
            lines = list(lines) + ["", ".. dropdown:: Definition", "   :icon: code", "",
                                   "   .. code-block:: systemverilog", ""]
            lines += ["      " + l if l.strip() else "" for l in body]
            lines.append("")
    # Links are relative to the page being written.
    depth = app.env.docname.count("/") if app.env.docname else 0
    prefix = "../" * depth
    out = []
    for line in lines:
        line = _DESIGN_REF.sub(lambda m: _link_design(m, prefix), line)
        line = _SPEC_REF.sub(lambda m: f":abbr:`IHI0050H (AMBA CHI Architecture Specification, Issue H)` {m.group(1)}", line)
        out.append(line)
    return out


def _skip_member(app, kind, name, obj, options, default):
    if "local" in (getattr(obj, "qualifiers", None) or []):
        return True
    if kind == "class" and getattr(obj, "from_macros", ()) and obj.name.endswith("_imp_t"):
        return True
    return None


def _patch_node_source() -> None:
    """WORKAROUND (sphinx-systemverilog 0.6.1): builder._node_source slices
    the decoded source text with pyslang's BYTE offsets, so every non-ASCII
    character earlier in the file (our sources cite "design §6.1") shifts a
    port's or parameter's signature by one: "nput logic clock,". Slice the
    UTF-8 bytes instead. Remove once fixed upstream; see
    ../sphinx-systemverilog-features.md, D1.
    """
    from sphinx_systemverilog.model import builder

    if getattr(builder, "_chi_docs_patched", False):
        return

    def _node_source(node, sm):
        try:
            start = node.getFirstToken().range.start
            end = node.getLastToken().range.end
            raw = sm.getSourceText(start.buffer).encode("utf-8")
            return builder._normalize_ws(raw[start.offset:end.offset].decode("utf-8", "replace"))
        except Exception:
            return builder._normalize_ws(str(node))

    builder._node_source = _node_source
    builder._chi_docs_patched = True


_LOCALPARAM = re.compile(
    r"^\s*localparam\s+(?P<type>.*?)\s*(?P<name>\b[A-Z][A-Z0-9_]*)\s*=\s*"
    r"(?P<value>[^;]*?)\s*(?:;\s*(?://\s*(?P<doc>.*))?)?$")


class ChiLocalparams(SphinxDirective):
    """``.. chi-localparams:: <source file relative to the repo root>``

    A table of the file's single-line package localparams: name, type,
    value and trailing comment.
    """

    required_arguments = 1
    has_content = False

    def run(self):
        root = os.path.dirname(os.path.dirname(_HERE))
        path = os.path.join(root, self.arguments[0])
        self.env.note_dependency(path)
        rows = []
        try:
            with open(path, encoding="utf-8") as fp:
                for line in fp:
                    m = _LOCALPARAM.match(line.rstrip())
                    if m and ";" in line:
                        rows.append(m)
        except OSError as e:
            return [self.state.document.reporter.warning(f"chi-localparams: {e}", line=self.lineno)]
        out = [".. list-table::", "   :header-rows: 1", "   :widths: 30 15 20 35", "",
               "   * - Name", "     - Type", "     - Value", "     - Notes"]
        for m in rows:
            out += [f"   * - ``{m['name']}``", f"     - ``{m['type'] or 'int'}``",
                    f"     - ``{m['value']}``", f"     - {m['doc'] or ''}"]
        node = nodes.container()
        self.state.nested_parse(StringList(out), self.content_offset, node)
        return node.children


def setup(app):
    app.add_directive("chi-localparams", ChiLocalparams)
    _patch_node_source()
    _SECTIONS.update(_design_sections())
    app.connect("sv-autodoc-process-doc", _process_doc)
    app.connect("sv-autodoc-skip-member", _skip_member)
    return {"parallel_read_safe": True, "parallel_write_safe": True}
