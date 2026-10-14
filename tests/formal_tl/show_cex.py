#!/usr/bin/env python3
"""Print a tests/formal_tl counterexample as the transaction it describes.

fw-hdl's prover reports each randomized value as one integer: here a whole
chi_ff_req_t or chi_ff_msg_t. This decodes them field by field, with the
enum names from chi_types_pkg. The messages after the end of the
transaction are all zero (the test constrains them so) and not printed.

  show_cex.py <test>.cex.json [...]
"""
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
TYPES = os.path.join(ROOT, "src", "types", "chi_types_pkg.sv")

# Packed layouts, MSB first, as declared in src/flow/chi_flow_fsm_pkg.sv.
REQ = [("opcode", 7, "REQ"), ("order", 2, "ORDER"), ("exp_comp_ack", 1, None),
       ("allow_retry", 1, None), ("excl", 1, None), ("do_dwt", 1, None),
       ("device", 1, None), ("from_home", 1, None), ("ids_expected", 4, None),
       ("window", 64, None)]
MSG = [("is_dat", 1, None), ("rsp_op", 5, "RSP"), ("dat_op", 4, "DAT"),
       ("resp_err", 2, "RESPERR"), ("resp", 3, None), ("data_id", 2, None),
       ("from_tgt", 1, None), ("from_src", 1, None), ("via_dwt", 1, None),
       ("src", 16, None), ("home_nid", 16, None), ("dbid", 12, None),
       ("be", 64, None), ("cov", 64, None)]


SNP = [("opcode", 5, "SNP"), ("ret_to_src", 1, None), ("dngsd", 1, None), ("ids_expected", 4, None)]


def enums():
    names = {}
    for m in re.finditer(r"CHI_(REQ|RSP|DAT|SNP|ORDER|RESPERR)_(\w+)\s*=\s*\d+'([hb])([0-9a-fA-F_]+)",
                         open(TYPES).read()):
        kind, name, base, digits = m.groups()
        v = int(digits.replace("_", ""), 16 if base == "h" else 2)
        names.setdefault(kind, {}).setdefault(v, name)
    return names


def unpack(value, layout):
    total = sum(w for _, w, _ in layout)
    out, pos = {}, total
    for name, w, _ in layout:
        pos -= w
        out[name] = (value >> pos) & ((1 << w) - 1)
    return out


def show(path, names):
    cex = json.load(open(path))
    f = cex["failure"]
    print("%s: %s:%d" % (cex["test"], os.path.relpath(f["file"], ROOT), f["line"]))
    print("  fails: %s" % " ".join(f["expr"].split()))
    req = None
    for site in cex["randomize"]:
        for v in site["vars"]:
            if v["name"] == "r":
                req = unpack(v["value"], REQ)
                print("  request  %s Order=%s ExpCompAck=%d AllowRetry=%d Excl=%d DoDWT=%d "
                      "Device=%d %s DataIDs=%s"
                      % (names["REQ"].get(req["opcode"], hex(req["opcode"])),
                         names["ORDER"][req["order"]], req["exp_comp_ack"], req["allow_retry"],
                         req["excl"], req["do_dwt"], req["device"],
                         "HN->SN" if req["from_home"] else "RN->HN",
                         format(req["ids_expected"], "04b")))
            elif v["name"] == "q":
                q = unpack(v["value"], SNP)
                print("  snoop    %s RetToSrc=%d DoNotGoToSD=%d DataIDs=%s"
                      % (names["SNP"].get(q["opcode"], hex(q["opcode"])), q["ret_to_src"],
                         q["dngsd"], format(q["ids_expected"], "04b")))
            elif re.fullmatch(r"m\d+", v["name"]):
                if v["value"] == 0:     # after the end of the transaction
                    continue
                m = unpack(v["value"], MSG)
                if m["is_dat"]:
                    op = "DAT " + names["DAT"].get(m["dat_op"], hex(m["dat_op"]))
                    extra = " DataID=%d Resp=%d" % (m["data_id"], m["resp"])
                    if req and not (req["opcode"] in (3, 4)):
                        extra += " BE=%016x" % m["be"]
                else:
                    op = "RSP " + names["RSP"].get(m["rsp_op"], hex(m["rsp_op"]))
                    extra = " DBID=%x" % m["dbid"]
                who = "target" if m["from_tgt"] else ("requester" if m["from_src"] else "other node")
                print("  %-3s      %-30s RespErr=%-5s from %s%s%s"
                      % (v["name"], op, names["RESPERR"][m["resp_err"]], who,
                         " via ReturnNID" if m["via_dwt"] else "", extra))
    print()


def main():
    names = enums()
    for p in sys.argv[1:]:
        show(p, names)
    return 0


if __name__ == "__main__":
    sys.exit(main())
