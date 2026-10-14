#!/usr/bin/env python3
"""Prove the transaction-level properties of the flow automaton, of the
snoop automaton and of the test Home's choices (design §9 F4).

Runs fw-hdl's formal SVUnit prover (python -m fw.hdl.formal) on
chi_flow_fsm_unit_test.sv, chi_flow_snp_unit_test.sv and
chi_home_plan_unit_test.sv and reads its results:

  property (any other test)   proven = pass; counterexample = FAIL
  cover_<goal>                counterexample = reached (the witness is
                              printed as a message sequence); proven =
                              UNREACHABLE, a failure: some property above
                              may hold only vacuously

  run.py [-o DIR] [--solver S] [--timeout T] [-k PATTERN] [--tables PKG] [-q]

--tables proves against another generated chi_flow_tables_pkg.sv (used by
tables/table_teeth.py --formal). Exit status 0 when every property is proven
and every cover reached.
"""
import argparse
import json
import os
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, HERE)
import show_cex  # noqa: E402

# The kit's own packages/, or the consuming project's when the kit is a
# dependency (IVPM_PACKAGES, as flow.yaml's package-map).
SVUNIT = os.path.join(os.environ.get("IVPM_PACKAGES") or os.path.join(ROOT, "packages"),
                      "svunit", "svunit_base")
TESTS = [os.path.join(HERE, "chi_flow_fsm_unit_test.sv"),
         os.path.join(HERE, "chi_flow_snp_unit_test.sv"),
         os.path.join(HERE, "chi_home_plan_unit_test.sv")]


def sources(tables):
    return [os.path.join(SVUNIT, "junit-xml", "junit_xml.sv"),
            os.path.join(SVUNIT, "svunit_pkg.sv"),
            os.path.join(ROOT, "src", "types", "chi_types_pkg.sv"),
            tables or os.path.join(ROOT, "src", "gen", "chi_flow_tables_pkg.sv"),
            os.path.join(ROOT, "src", "gen", "chi_coh_rules_pkg.sv"),
            os.path.join(ROOT, "src", "flow", "chi_flow_fsm_pkg.sv"),
            os.path.join(ROOT, "src", "flow", "chi_home_plan_pkg.sv"),
            os.path.join(ROOT, "tests", "oracle", "chi_spec_oracle_pkg.sv")]


def test_names():
    """Every test of the files: `SVTEST(x) and the cover macros' cover_*."""
    out = []
    for test in TESTS:
        in_define = False
        for line in open(test):
            body = in_define or "`define" in line      # not a use: a macro's text
            in_define = body and line.rstrip().endswith("\\")
            if body:
                continue
            for mac, pre in (("`SVTEST(", ""), ("`FF_COVER(", "cover_"), ("`HP_COVER(", "cover_home_"),
                             ("`FF_COVER_REQ(", "cover_req_"), ("`FF_COVER_RSP(", "cover_"),
                             ("`FF_COVER_DAT(", "cover_"), ("`FS_COVER(", "cover_snp_")):
                if mac in line:
                    out.append(pre + line.split(mac)[1].split(")")[0].split(",")[0].strip())
    return out


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("-o", dest="workdir", default="formal_tl.d")
    ap.add_argument("--solver", default="bitwuzla")
    ap.add_argument("--timeout", type=float, default=300)
    ap.add_argument("-k", dest="pattern", action="append", default=[],
                    help="only the tests whose name contains PATTERN (repeatable)")
    ap.add_argument("--tables", help="another generated chi_flow_tables_pkg.sv")
    ap.add_argument("-q", dest="quiet", action="store_true", help="no witnesses")
    a = ap.parse_args()

    os.makedirs(a.workdir, exist_ok=True)
    for f in os.listdir(a.workdir):          # stale counterexamples
        if f.endswith(".cex.json"):
            os.remove(os.path.join(a.workdir, f))
    cmd = [sys.executable, "-m", "fw.hdl.formal", *sources(a.tables),
           "-I", SVUNIT, "-I", os.path.join(SVUNIT, "junit-xml"),
           *[x for t in TESTS for x in ("--tests", t)], "--solver", a.solver, "--timeout", str(a.timeout),
           "-o", a.workdir]
    for n in test_names():
        if any(p in n for p in a.pattern):
            cmd += ["--test", n]
    t0 = time.time()
    p = subprocess.run(cmd, cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    res_path = os.path.join(a.workdir, "results.json")
    if not os.path.exists(res_path):
        sys.stdout.write(p.stdout)
        return 2
    results = json.load(open(res_path))["results"]

    bad = 0
    names = show_cex.enums()
    print("%-16s %-40s %8s" % ("result", "test", "seconds"))
    for r in results:
        cover = r["test"].startswith("cover_")
        st = r["status"]
        if cover:
            verdict = {"counterexample": "reached", "proven": "UNREACHABLE"}.get(st, st.upper())
            ok = st == "counterexample"
        else:
            verdict = {"proven": "proven", "counterexample": "COUNTEREXAMPLE"}.get(st, st.upper())
            ok = st == "proven"
        bad += not ok
        print("%-16s %-40s %8.2f" % (verdict, r["test"], r["seconds"]))
        if st not in ("proven", "counterexample"):
            print("    %s" % r.get("message", ""))
    print("%d tests, %d not as required (%.1fs, %s)"
          % (len(results), bad, time.time() - t0, a.solver))

    if not a.quiet:
        for r in results:
            if r["status"] == "counterexample":
                cex = os.path.join(a.workdir, r["test"] + ".cex.json")
                print()
                print("%s %s:" % ("witness" if r["test"].startswith("cover_") else "COUNTEREXAMPLE",
                                  r["test"]))
                show_cex.show(cex, names)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
