#!/usr/bin/env python3
"""Table-cell mutation teeth for tables/chi_flows.yaml (design §9 F3).

Each mutant changes one cell of the flow tables -- drops a permitted value,
adds a forbidden one, drops a forbid term, flips a shape key -- regenerates
src/gen/chi_flow_tables_pkg.sv from it and runs the L2 suites. A mutant is
KILLED when a suite fails. A mutant that survives is either a test gap or a
cell the implemented subset cannot tell apart; the second kind is listed in
EXPECTED_SURVIVORS with the reason, and anything else surviving fails the run.

The checked-in package is restored afterwards (and on ^C), and checked.

  table_teeth.py               run every mutant
  table_teeth.py --list        list the mutants
  table_teeth.py -k PATTERN    run the mutants whose id contains PATTERN
  table_teeth.py --report F    also write a Markdown report to F
  table_teeth.py --formal      judge each mutant by the transaction-level
                               proofs (tests/formal_tl/run.py) instead of the
                               L2 suites; the checked-in package is untouched
"""
import argparse
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gen_flow_tables as g  # noqa: E402

# Each suite is run whole (both views); the first to fail kills the mutant.
SUITES = ["suites.l2-checker-teeth", "suites.l2-rn-sn"]

# The value domains "add" mutants draw from.
ORDERS = ["NONE", "REQ_ACCEPTED", "REQ", "ENDPOINT"]
RESPERRS = ["OK", "EXOK", "DERR", "NDERR"]

# Mutants that cannot be killed by a test of the implemented subset, and why.
EXPECTED_SURVIVORS = {
    "choices.dmt.forbid.0.order +REQ_ACCEPTED":
        "DMT is judged on RN-to-HN reads, which may not use ReqAccepted (R10)",
    "choices.sep.forbid.0.order +REQ_ACCEPTED":
        "separate responses are judged on RN-to-HN reads, which may not use ReqAccepted (R10)",
}


# ---- mutant enumeration ------------------------------------------------------
# A mutant is (id, fn) where fn edits a fresh copy of the tables in place.

def _drop(path, v):
    def fn(t):
        lst = _get(t, path)
        lst.remove(v)
    return fn


def _add(path, v):
    def fn(t):
        _get(t, path).append(v)
    return fn


def _get(t, path):
    for k in path:
        t = t[k]
    return t


def _lists(t):
    """Every mutable list cell: (path, domain to add from, or None)."""
    cls = t["classes"]
    writes = cls["write"]["requests"]
    cbs = cls["copyback"]["requests"]
    coh = cls["dataless"]["requests"] + [r for r in cls["read"]["requests"]
                                         if r not in ("READ_NO_SNP", "READ_ONCE")]
    all_reqs = [r for d in cls.values() for r in d["requests"]]
    for c, d in cls.items():
        others = [o for o in cls if o != c]
        for k in ("requests", "rsp", "dat"):
            other = sorted({x for o in others for x in cls[o][k]} - set(d[k]))
            yield ("classes", c, k), (other if k != "requests" else None)
    yield ("order", "rn_to_hn"), ORDERS
    yield ("order", "hn_to_sn"), ORDERS
    yield ("order", "nonzero_only_for"), None
    for ch, d in t["choices"].items():
        for i, term in enumerate(d.get("forbid", [])):
            for f in term:
                dom = ORDERS if f == "order" else [0, 1]
                yield ("choices", ch, "forbid", i, f), dom
    for rq, msgs in t["resperr"].items():
        for m in msgs:
            yield ("resperr", rq, m), RESPERRS
    yield ("to_subordinate",), sorted(set(writes + cls["read"]["requests"]) - set(t["to_subordinate"]))
    # A CopyBack's Excl bit is its CAH: not a cell of `exclusive`.
    yield ("exclusive",), sorted(set(all_reqs) - set(cbs) - set(t["exclusive"]))
    yield ("comp_ack", "required"), sorted(set(coh) - set(t["comp_ack"]["required"]))
    yield ("comp_ack", "forbidden"), sorted(set(coh) - set(t["comp_ack"]["forbidden"]))
    yield ("copyback_comp_needs_cah",), None
    yield ("write_data", "full_be"), writes + cbs
    yield ("write_data", "cancel", "from_requester"), writes
    yield ("write_data", "cancel", "from_home"), writes
    sn = t["snoops"]
    snoops = ["ONCE", "CLEAN", "SHARED", "UNIQUE", "CLEAN_SHARED", "CLEAN_INVALID", "MAKE_INVALID"]
    yield ("snoops", "requests"), None
    yield ("snoops", "rsp"), ["SNP_RESP_FWDED"]
    yield ("snoops", "dat"), ["SNP_RESP_DATA_FWDED"]
    yield ("snoops", "no_data"), sorted(set(snoops) - set(sn["no_data"]))
    for m in sn["resperr"]:
        yield ("snoops", "resperr", m), RESPERRS
    yield ("snoops", "full_be"), sorted(set(sn["dat"]) - set(sn["full_be"]))


def mutants(t):
    out = []
    for path, dom in _lists(t):
        lst = _get(t, path)
        pid = ".".join(str(p) for p in path)
        # An empty list is not a table (drop the term instead), except where
        # empty has a meaning of its own.
        if len(lst) > 1 or path[0] in ("snoops", "comp_ack", "copyback_comp_needs_cah"):
            for v in lst:
                if path[0] == "resperr" and v == "OK":
                    continue  # OK is always permitted; the cell is documentation
                out.append(("%s -%s" % (pid, v), _drop(path, v)))
        for v in (dom or []):
            if v not in lst:
                out.append(("%s +%s" % (pid, v), _add(path, v)))
    for ch, d in t["choices"].items():
        for i in range(len(d.get("forbid", []))):
            def fn(t, ch=ch, i=i):
                del t["choices"][ch]["forbid"][i]
            out.append(("choices.%s.forbid.%d deleted" % (ch, i), fn))
    for si, s in enumerate(t["shapes"]):
        for f in s["when"]:
            def fn(t, si=si, f=f):
                w = t["shapes"][si]["when"]
                w[f] = 1 - w[f]
            out.append(("shapes.%s.when.%s flipped" % (s["name"], f), fn))
        if s.get("produced", True):
            def fn(t, si=si):
                t["shapes"][si]["produced"] = False
            out.append(("shapes.%s not produced" % s["name"], fn))
    return out


# ---- running -----------------------------------------------------------------

def dfm_cmd(root):
    """dfm from the environment this runs in (the kit's own, or a consuming
    project's when the kit is a dependency); else through the kit's direnv."""
    return ["dfm"] if shutil.which("dfm") else ["direnv", "exec", root, "dfm"]


def run_suites(root):
    """(killed, which suite, kind) -- kind is 'test' or 'build'."""
    for s in SUITES:
        p = subprocess.run(dfm_cmd(root) + ["run", s, "-u", "log"],
                           cwd=root, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                           text=True)
        # A bare suite task does not gate (`tests`/`smoke` do, through the
        # suite report): read the SVUnit verdict of each (suite, view) case.
        verdicts = re.findall(r"SVUnit (pass|fail|error):", p.stdout)
        if p.returncode != 0 or not verdicts or any(v != "pass" for v in verdicts):
            build = not verdicts  # never reached a simulation
            return True, s, ("build" if build else "test")
    return False, None, None


def run_formal(root, text, work):
    """(killed, which, kind) by the transaction-level proofs, on a copy."""
    pkg = os.path.join(work, "chi_flow_tables_pkg.sv")
    with open(pkg, "w") as f:
        f.write(text)
    p = subprocess.run([sys.executable, os.path.join(root, "tests", "formal_tl", "run.py"),
                        "-q", "--tables", pkg, "-o", os.path.join(work, "fv")],
                       cwd=root, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    if p.returncode == 0:
        return False, None, None
    if p.returncode != 1:
        return True, "formal_tl", "build"
    failed = [l.split()[1] for l in p.stdout.splitlines()
              if l.split() and l.split()[0] in ("COUNTEREXAMPLE", "UNREACHABLE")]
    return True, ",".join(failed) or "formal_tl", "test"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--list", action="store_true")
    ap.add_argument("-k", dest="pattern")
    ap.add_argument("--report")
    ap.add_argument("--formal", action="store_true")
    a = ap.parse_args()

    base = g.load()
    ms = mutants(base)
    if a.pattern:
        ms = [m for m in ms if a.pattern in m[0]]
    if a.list:
        for mid, _ in ms:
            print(mid + ("   (expected survivor)" if mid in EXPECTED_SURVIVORS else ""))
        print("%d mutants" % len(ms))
        return 0

    # The unmutated package, from the tables (not the checked-in file, which
    # a concurrent simulation run may be mutating).
    orig = g.gen(g.load())
    work = tempfile.mkdtemp(prefix="table_teeth_") if a.formal else None

    def restore(*_):
        if not a.formal:      # --formal never writes the checked-in package
            with open(g.OUT, "w") as f:
                f.write(orig)
        if _:
            sys.exit(130)
    signal.signal(signal.SIGINT, restore)
    signal.signal(signal.SIGTERM, restore)

    root = g.ROOT
    # The unmutated tables must pass, or every mutant is a "build failure"
    # of the harness (no dfm, no environment), not of the mutant.
    if not a.formal:
        killed, suite, kind = run_suites(root)
    else:
        killed, suite, kind = run_formal(root, orig, work)
    if killed:
        print("baseline: the unmutated tables fail %s (%s); fix that first" % (suite, kind))
        return 2
    rows = []
    t0 = time.time()
    try:
        for n, (mid, fn) in enumerate(ms, 1):
            t = g.load()
            fn(t)
            try:
                text = g.gen(t)
            except g.TableError as e:
                rows.append((mid, "killed", "generator"))
                print("[%d/%d] %-60s killed generator (%s)" % (n, len(ms), mid, e), flush=True)
                continue
            if text == orig:
                rows.append((mid, "no-op", "-"))
                print("[%d/%d] %-60s no-op" % (n, len(ms), mid), flush=True)
                continue
            if a.formal:
                killed, suite, kind = run_formal(root, text, work)
            else:
                with open(g.OUT, "w") as f:
                    f.write(text)
                killed, suite, kind = run_suites(root)
            if killed:
                res = "killed" if kind == "test" else "BUILD-FAIL"
                where = suite.split(".")[-1] if not a.formal else suite
            else:
                res = "expected" if mid in EXPECTED_SURVIVORS else "SURVIVED"
                where = "-"
            rows.append((mid, res, where))
            print("[%d/%d] %-60s %s %s" % (n, len(ms), mid, res, where), flush=True)
    finally:
        restore()

    bad = [r for r in rows if r[1] in ("SURVIVED", "BUILD-FAIL")]
    stale = [m for m in EXPECTED_SURVIVORS
             if any(r[0] == m and r[1] == "killed" for r in rows)]
    killed = sum(1 for r in rows if r[1] == "killed")
    summary = ("%d mutants: %d killed, %d expected survivors, %d no-op, "
               "%d unexpected survivors, %d build failures (%.0fs)"
               % (len(rows), killed, sum(1 for r in rows if r[1] == "expected"),
                  sum(1 for r in rows if r[1] == "no-op"),
                  sum(1 for r in rows if r[1] == "SURVIVED"),
                  sum(1 for r in rows if r[1] == "BUILD-FAIL"), time.time() - t0))
    print(summary)
    for m in stale:
        print("note: %s is listed as an expected survivor but was killed" % m)

    if a.report:
        with open(a.report, "w") as f:
            f.write("# Table-cell mutation teeth%s\n\n%s\n\n"
                    % (" (transaction-level proofs only)" if a.formal else "", summary))
            f.write("| Mutant | Result | Caught by |\n|---|---|---|\n")
            for mid, res, where in rows:
                why = EXPECTED_SURVIVORS.get(mid)
                f.write("| `%s` | %s | %s |\n" % (mid, res + (" (%s)" % why if why else ""), where))

    chk = subprocess.run([sys.executable, os.path.join(root, "tables", "gen_flow_tables.py"), "--check"])
    return 1 if (bad or chk.returncode) else 0


if __name__ == "__main__":
    sys.exit(main())
