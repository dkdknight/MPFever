"""Offline test (0.9.19, #714): a report over the report service's limit always fits, whatever it holds.

Kevin's report of 2027-01-01 was 32 MB and came with no logs: the service has no trace of it, and GitHub takes 25 MB. Until
0.9.18 Reporter.Shrink halved the largest log, 16 times at most; a report with dozens of files of a middle size (the drift dumps
of several checks, each of them on both players' sides) stayed over the limit and was not sent.
  - Reporter.Fit: the files there twice first (13.7 MB of the 33 MB of #677), then the large logs, the drifts between the first
    and the last, the other logs, the dumps, and any other file; report.txt, players.txt and the crash's summary never;
  - it stops when the report fits, not after a number of cuts; left_out.txt says what was done;
  - MPFEVER_REPORTFIT=0: as before (16 cuts);
  - the launcher's self-test (RunReportFit0919) runs the real code (MPFever.exe --selftest, run by build.bat and the CI).
Run: python tests/test_reportfit0919.py
"""
import os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
L = os.path.join(HERE, "..", "launcher")
rp = open(os.path.join(L, "Reporter.cs"), encoding="utf-8-sig").read().replace("\r\n", "\n")
st = open(os.path.join(L, "SelfTest.cs"), encoding="utf-8-sig").read().replace("\r\n", "\n")
fails = []


def check(cond, name):
    print(("ok   " if cond else "FAIL ") + name)
    if not cond:
        fails.append(name)


def body(start):
    i = rp.find(start)
    return rp[i:rp.find("\n        }\n", i)] if i >= 0 else ""


sh, fit, nx = body("public static List<string> Shrink("), body("static List<string> Fit("), body("static List<Part> NextCuts(")
check('"MPFEVER_REPORTFIT") != "0") return Fit(zip, max);' in sh and "round < 16" in sh, "Shrink: Fit, and the 16 cuts with MPFEVER_REPORTFIT=0")
check(0 < fit.find("Twice(bytes, Parts(bytes))") < fit.find("NextCuts("), "Fit: the identical copies before anything is shortened")
check("bytes.Length > goal" in fit and "left_out.txt" in fit, "  until it fits; left_out.txt says what was done")
order = [nx.find(x) for x in ("Largest(logs, 256 * 1024", "checks.Skip(1).Take(checks.Count - 2)", "Largest(logs, 64 * 1024", "&& DriftDump(p.Name)).ToList(), 64 * 1024", "parts.Where(Sendable).OrderByDescending")]
check(min(order) > 0 and order == sorted(order), "NextCuts: large logs, drifts between the first and the last, other logs, dumps, any other file")
keep = re.search(r"static bool Sendable\(Part p\) =>.*", rp)
check(keep and all('"%s"' % n in keep.group(0) for n in ("report.txt", "players.txt", "crash_summary.txt")), "report.txt, players.txt and the crash's summary never")
check("ok &= RunReportFit0919();" in st, "the launcher's self-test runs the real code")

print(f"\n{len(fails)} failure(s)" if fails else "\nall passed")
sys.exit(1 if fails else 0)
