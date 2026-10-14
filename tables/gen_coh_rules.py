#!/usr/bin/env python3
"""Generate src/gen/chi_coh_rules_pkg.sv from tables/chi_coh_rules.yaml.

The generated package is plain, synthesizable SystemVerilog: 2-state pure
functions over chi_types_pkg enums, answering "does the spec permit this?"
for a caching Requester's requests, completions, CopyBacks and snoop
responses. Plan functions are proven against it; checkers and the RN-F
adapter call it (fw-ic-chi design §5).

  gen_coh_rules.py            write the package
  gen_coh_rules.py --check    exit 1 if the checked-in package is stale
  gen_coh_rules.py --stdout   print it
"""
import argparse
import json
import os
import sys

import yaml

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "tables", "chi_coh_rules.yaml")
OUT = os.path.join(ROOT, "src", "gen", "chi_coh_rules_pkg.sv")

KINDS = ["comp", "comp_data", "data_sep_resp", "cb_data", "comp_ack",
         "snp_resp", "snp_resp_data", "snp_resp_data_ptl"]
# The opcode each kind is carried by.
KIND_OPCODE = {
    "comp": ("rsp", "CHI_RSP_COMP"),
    "comp_ack": ("rsp", "CHI_RSP_COMP_ACK"),
    "snp_resp": ("rsp", "CHI_RSP_SNP_RESP"),
    "comp_data": ("dat", "CHI_DAT_COMP_DATA"),
    "data_sep_resp": ("dat", "CHI_DAT_DATA_SEP_RESP"),
    "cb_data": ("dat", "CHI_DAT_COPY_BACK_WRITE_DATA"),
    "snp_resp_data": ("dat", "CHI_DAT_SNP_RESP_DATA"),
    "snp_resp_data_ptl": ("dat", "CHI_DAT_SNP_RESP_DATA_PTL"),
}
# Which kinds each part of the table may name.
PART_KINDS = {
    "comp": {"comp", "comp_data"},
    "sep": {"data_sep_resp"},
    "data": {"cb_data"},
    "ack": {"comp_ack"},
    "rsp": {"snp_resp", "snp_resp_data", "snp_resp_data_ptl"},
}


class TableError(Exception):
    """The rules are inconsistent."""


def load(path=SRC):
    """The rules, with YAML anchors unshared."""
    with open(path) as f:
        return json.loads(json.dumps(yaml.safe_load(f)))


def cs(s): return "CHI_CS_" + s
def ck(k): return "CHI_CK_" + k.upper()
def req(x): return "CHI_REQ_" + x
def snp(x): return "CHI_SNP_" + x


def inside(var, items):
    return "%s inside {%s}" % (var, ", ".join(items))


class Rules:
    def __init__(self, t):
        self.t = t
        self.states = t["states"]
        self.rsp = t["responses"]
        for n, r in self.rsp.items():
            if r["kind"] not in KINDS:
                raise TableError("response %s: unknown kind %s" % (n, r["kind"]))
            for s in r.get("means", []):
                self.state(s, "response %s" % n)

    def state(self, s, where):
        if s not in self.states:
            raise TableError("%s: unknown state %s" % (where, s))
        return s

    def resp(self, name, part, where):
        if name not in self.rsp:
            raise TableError("%s: unknown response %s" % (where, name))
        r = self.rsp[name]
        if r["kind"] not in PART_KINDS[part]:
            raise TableError("%s: %s is a %s, not allowed in `%s`" % (where, name, r["kind"], part))
        return (r["kind"], r["resp"])

    # (op) -> {state: set of (kind, resp, final)}
    def completions(self):
        out = {}
        for op, d in self.t["requests"].items():
            cells = {s: set() for s in self.states}
            for i, row in enumerate(d.get("rows", [])):
                where = "requests.%s.rows[%d]" % (op, i)
                for s in row["at"]:
                    self.state(s, where)
                    fin = s if row["final"] == "same" else self.state(row["final"], where)
                    for n in row.get("comp", []):
                        k, r = self.resp(n, "comp", where)
                        cells[s].add((k, r, fin))
                    for n in row.get("sep", []):
                        k, r = self.resp(n, "sep", where)
                        cells[s].add((k, r, fin))
            out[op] = cells
        return out

    # (op) -> {before: set of (kind, resp, final)}
    def copybacks(self):
        out = {}
        no_data = [self.state(s, "copyback_no_data_from") for s in self.t["copyback_no_data_from"]]
        for op, d in self.t["copyback"].items():
            cells = {s: set() for s in self.states}
            for i, row in enumerate(d["rows"]):
                where = "copyback.%s.rows[%d]" % (op, i)
                b = self.state(row["before"], where)
                fin = self.state(row["final"], where)
                for n in row["data"]:
                    cells[b].add(self.resp(n, "data", where) + (fin,))
                for n in row["ack"]:
                    cells[b].add(self.resp(n, "ack", where) + (fin,))
                if b in no_data:        # B4.11.1: no valid data, state I in the response
                    cells[b].add(self.resp("CopyBackWriteData_I", "data", where) + (fin,))
                    cells[b].add(self.resp("CompAck_I", "ack", where) + (fin,))
            out[op] = cells
        return out

    def issue(self, op):
        if op in self.t["requests"]:
            d = self.t["requests"][op]["issue"]
            exp, per = d.get("expected", []), d.get("permitted", [])
        else:
            exp, per = self.t["copyback"][op]["issue"], []
        for s in exp + per:
            self.state(s, "%s.issue" % op)
        if set(exp) & set(per):
            raise TableError("%s.issue: %s both expected and permitted" % (op, sorted(set(exp) & set(per))))
        return exp, per

    # (op) -> {(at, ret): list of (kind, resp, final, dngsd)}
    def snoops(self):
        out = {}
        for op, rows in self.t["snoops"].items():
            cells = {}
            seen = set()
            for i, row in enumerate(rows):
                where = "snoops.%s[%d]" % (op, i)
                at = self.state(row["at"], where)
                fin = self.state(row["final"], where)
                also = [self.state(s, where) for s in row.get("also", [])]
                if fin in also:
                    raise TableError("%s: final %s also listed as permitted" % (where, fin))
                ret = str(row["ret"])
                if ret not in ("X", "0", "1"):
                    raise TableError("%s: ret must be X, 0 or 1" % where)
                key = (at, fin, ret)
                if key in seen:
                    raise TableError("%s: second row for (at %s, final %s, ret %s)" % (where, at, fin, ret))
                seen.add(key)
                for n in row["rsp"]:
                    k, r = self.resp(n, "rsp", where)
                    # B4.5 Tables B4.31/B4.33: the response must be able to
                    # report the row's final expected state.
                    if fin not in self.rsp[n]["means"]:
                        raise TableError("%s: %s cannot report final state %s (B4.5 says %s)"
                                         % (where, n, fin, self.rsp[n]["means"]))
                    for f in [fin] + also:
                        for rv in (("0", "1") if ret == "X" else (ret,)):
                            cells.setdefault((at, rv), []).append((k, r, f, bool(row.get("dngsd")) and f == fin))
            out[op] = cells
        return out


def triple(k, r, f):
    return "(k == %s && resp == 3'b%s && fin == %s)" % (ck(k), format(r, "03b"), cs(f))


def gen(t):
    R = Rules(t)
    o = []
    w = o.append
    w("// GENERATED by tables/gen_coh_rules.py from tables/chi_coh_rules.yaml.")
    w("// Do not edit: change the table and regenerate. The yaml cites the")
    w("// IHI0050H tables each rule comes from.")
    w("package chi_coh_rules_pkg;")
    w("    import chi_types_pkg::*;")
    w("")
    w("    /* verilator lint_off UNUSEDSIGNAL */")
    w("    /* verilator lint_off UNUSEDPARAM */")
    w("")
    w("    // Cache line states (B4.1).")
    w("    typedef enum bit [2:0] {%s} chi_cstate_e;" % ", ".join(cs(s) for s in R.states))
    w("")
    w("    // What a response is, beyond its opcode: which table its Resp field")
    w("    // encoding comes from (B4.5).")
    w("    typedef enum bit [3:0] {CHI_CK_NONE, %s} chi_coh_kind_e;" % ", ".join(ck(k) for k in KINDS))
    w("")
    for ch, enum_t in (("rsp", "chi_rsp_opcode_e"), ("dat", "chi_dat_opcode_e")):
        w("    function automatic chi_coh_kind_e chi_coh_kind_%s(%s op);" % (ch, enum_t))
        w("        case (op)")
        for k in KINDS:
            c, opc = KIND_OPCODE[k]
            if c == ch:
                w("            %s: return %s;" % (opc, ck(k)))
        w("            default: return CHI_CK_NONE;")
        w("        endcase")
        w("    endfunction")
    w("")

    # ---- issue
    ops = list(t["requests"]) + list(t["copyback"])
    w("    // The requests these rules cover.")
    w("    function automatic bit chi_coh_req_known(chi_req_opcode_e op);")
    w("        return %s;" % inside("op", [req(x) for x in ops]))
    w("    endfunction")
    w("")
    for fn, which in (("ok", "expected or permitted"), ("expected", "expected")):
        w("    // A request may be sent with the line in state s (%s;" % which)
        w("    // B4.7 Tables B4.38, B4.43, B4.44).")
        w("    function automatic bit chi_coh_req_%s(chi_req_opcode_e op, chi_cstate_e s);" % fn)
        w("        case (op)")
        for op in ops:
            exp, per = R.issue(op)
            sts = exp + (per if fn == "ok" else [])
            w("            %s: return %s;" % (req(op), inside("s", [cs(x) for x in sts])))
        w("            default: return 1'b0;")
        w("        endcase")
        w("    endfunction")
    w("")

    # ---- completions
    def emit_cells(fn, sig, cells_by_op, conv):
        w("    function automatic bit %s(%s);" % (fn, sig))
        w("        case (op)")
        for op, cells in cells_by_op.items():
            arms = [(s, sorted(c)) for s, c in cells.items() if c]
            if not arms:
                continue
            w("            %s:" % conv(op))
            w("                case (s)")
            for s, c in arms:
                w("                    %s: return %s;" % (cs(s), " ||\n                        ".join(triple(*x) for x in c)))
            w("                    default: return 1'b0;")
            w("                endcase")
        w("            default: return 1'b0;")
        w("        endcase")
        w("    endfunction")
        w("")

    w("    // Request op may complete with this (kind, Resp), leaving the line in")
    w("    // fin; s is the line's state when the completion arrives (B4.7.1")
    w("    // Table B4.38, B4.7.2 Table B4.43). For separate responses, the")
    w("    // DataSepResp carries the state.")
    emit_cells("chi_coh_cmp_ok",
               "chi_req_opcode_e op, chi_cstate_e s, chi_coh_kind_e k, bit [2:0] resp, chi_cstate_e fin",
               R.completions(), req)
    w("    // CopyBack op may send this CopyBackWriteData (after CompDBIDResp) or")
    w("    // CompAck (after Comp), leaving the line in fin; s is the line's state")
    w("    // when it is sent (B4.7.3 Table B4.44, B4.11.1).")
    emit_cells("chi_coh_cb_ok",
               "chi_req_opcode_e op, chi_cstate_e s, chi_coh_kind_e k, bit [2:0] resp, chi_cstate_e fin",
               R.copybacks(), req)

    # ---- snoops
    sn = R.snoops()
    w("    // The snoops these rules cover.")
    w("    function automatic bit chi_coh_snp_known(chi_snp_opcode_e op);")
    w("        return %s;" % inside("op", [snp(x) for x in sn]))
    w("    endfunction")
    w("")
    w("    // A snoopee with the line in s may answer snoop op (RetToSrc ret,")
    w("    // DoNotGoToSD dngsd) with this (kind, Resp), leaving the line in fin")
    w("    // (B4.8.1 Tables B4.46-B4.49, B4.9, B4.10).")
    w("    function automatic bit chi_coh_snp_ok(chi_snp_opcode_e op, chi_cstate_e s, bit ret, bit dngsd,")
    w("                                          chi_coh_kind_e k, bit [2:0] resp, chi_cstate_e fin);")
    w("        case (op)")
    for op, cells in sn.items():
        w("            %s:" % snp(op))
        w("                case ({ret, s})")
        for (at, rv), lst in sorted(cells.items(), key=lambda x: (x[0][1], R.states.index(x[0][0]))):
            terms = []
            for k, r, f, dn in sorted(set(lst)):
                t_ = triple(k, r, f)
                if dn:
                    t_ = "(!dngsd && %s)" % t_
                terms.append(t_)
            w("                    {1'b%s, %s}: return %s;" % (rv, cs(at), " ||\n                        ".join(terms)))
        w("                    default: return 1'b0;")
        w("                endcase")
    w("            default: return 1'b0;")
    w("        endcase")
    w("    endfunction")
    w("")
    # ---- snoop fields
    sf = t["snoop_fields"]
    for key in ("ret_to_src_zero", "do_not_go_to_sd_one"):
        for x in sf[key]:
            if x not in sn:
                raise TableError("snoop_fields.%s: %s is not a covered snoop" % (key, x))
    w("    // The snoop fields a Home may set: RetToSrc must be 0 (B4.9) and")
    w("    // DoNotGoToSD must be 1 (B13.10.36) in some snoops.")
    w("    function automatic bit chi_coh_snp_fields_ok(chi_snp_opcode_e op, bit ret, bit dngsd);")
    w("        if (ret && (%s)) return 1'b0;" % inside("op", [snp(x) for x in sf["ret_to_src_zero"]]))
    w("        if (!dngsd && (%s)) return 1'b0;" % inside("op", [snp(x) for x in sf["do_not_go_to_sd_one"]]))
    w("        return 1'b1;")
    w("    endfunction")
    w("")

    # ---- the snoops a Home may send
    inv = t["invalidating"]
    for x in inv:
        if x not in sn:
            raise TableError("invalidating: %s is not a covered snoop" % x)
    hs = t["home_snoops"]
    if set(hs) != set(ops):
        raise TableError("home_snoops: must list exactly the covered requests "
                         "(missing %s, extra %s)" % (sorted(set(ops) - set(hs)), sorted(set(hs) - set(ops))))
    cmp_ = R.completions()
    for op, lst in hs.items():
        for x in lst:
            if x not in sn:
                raise TableError("home_snoops.%s: %s is not a covered snoop" % (op, x))
        # A request that always leaves the Requester Unique must invalidate
        # the other copies (B4.4.1), so every snoop it permits invalidates.
        # (ReadShared may also end Unique, but only when the snoops find no
        # other copy: that is the Home's choice of response, not of snoop.)
        fins = [f for c in cmp_.get(op, {}).values() for _, _, f in c]
        uniq = fins and all(f in ("UC", "UCE", "UD", "UDP") for f in fins)
        if uniq and any(x not in inv for x in lst):
            raise TableError("home_snoops.%s: always leaves the Requester Unique, so its snoops "
                             "must be invalidating (B4.4.1)" % op)
    for x in t["back_invalidate"]:
        if x not in inv:
            raise TableError("back_invalidate: %s is not invalidating" % x)
    w("    // Snoop op must leave the snoopee Invalid (B4.7.1.1.3). An invalidating")
    w("    // snoop must reach every other cached copy (B4.4.1).")
    w("    function automatic bit chi_coh_snp_invalidating(chi_snp_opcode_e op);")
    w("        return %s;" % inside("op", [snp(x) for x in inv]))
    w("    endfunction")
    w("")
    w("    // A Home may send snoop op for request rq (B4.4.2 Table B4.26 and its")
    w("    // substitutions; non-forwarding snoops only). Whether to snoop at all")
    w("    // is the Home's choice (B4.4.1, B4.4.2).")
    w("    function automatic bit chi_coh_home_snp_ok(chi_req_opcode_e rq, chi_snp_opcode_e op);")
    w("        case (rq)")
    for op, lst in hs.items():
        if lst:
            w("            %s: return %s;" % (req(op), inside("op", [snp(x) for x in lst])))
    w("            default: return 1'b0;")
    w("        endcase")
    w("    endfunction")
    w("")
    w("    // A Home may send snoop op with no request, to evict a line from a")
    w("    // snoop filter or interconnect cache (B4.4.2).")
    w("    function automatic bit chi_coh_home_binv_ok(chi_snp_opcode_e op);")
    w("        return %s;" % inside("op", [snp(x) for x in t["back_invalidate"]]))
    w("    endfunction")
    w("")

    # ---- silent transitions
    acts = []
    for i, row in enumerate(t["silent"]):
        where = "silent[%d]" % i
        R.state(row["from"], where); R.state(row["to"], where)
        if row["from"] == "UC" and row["to"] == "UCE":
            raise TableError("%s: UC -> UCE is never permitted (B4.6)" % where)
        if row["action"] not in acts:
            acts.append(row["action"])
    w("    // Why a cache changes state without a transaction (B4.6).")
    w("    typedef enum bit [2:0] {%s} chi_coh_silent_e;" % ", ".join("CHI_SILENT_" + a.upper() for a in acts))
    w("")
    w("    // A cache may move from s to fin silently, for this reason (B4.6")
    w("    // Tables B4.36, B4.37).")
    w("    function automatic bit chi_coh_silent_ok(chi_coh_silent_e a, chi_cstate_e s, chi_cstate_e fin);")
    w("        return %s;" % " ||\n               ".join(
        "(a == CHI_SILENT_%s && s == %s && fin == %s)" % (r["action"].upper(), cs(r["from"]), cs(r["to"]))
        for r in t["silent"]))
    w("    endfunction")
    w("")
    w("    /* verilator lint_on UNUSEDPARAM */")
    w("    /* verilator lint_on UNUSEDSIGNAL */")
    w("endpackage")
    return "\n".join(o) + "\n"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--check", action="store_true")
    ap.add_argument("--stdout", action="store_true")
    a = ap.parse_args()
    try:
        text = gen(load())
    except TableError as e:
        sys.stderr.write("%s: %s\n" % (os.path.relpath(SRC, ROOT), e))
        return 1
    if a.stdout:
        sys.stdout.write(text)
        return 0
    if a.check:
        cur = open(OUT).read() if os.path.exists(OUT) else ""
        if cur != text:
            sys.stderr.write("%s is stale: run tables/gen_coh_rules.py\n" % os.path.relpath(OUT, ROOT))
            return 1
        print("tables: %s is up to date" % os.path.relpath(OUT, ROOT))
        return 0
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    with open(OUT, "w") as f:
        f.write(text)
    print("wrote %s" % os.path.relpath(OUT, ROOT))
    return 0


if __name__ == "__main__":
    sys.exit(main())
