"""The report's line for a savegame the game could not load (0.9.14, #666, #667; Reporter.LoadFailure / LoadFailureNow in
launcher/Reporter.cs, ReportSummary in launcher/ReportShare.cs; switch MPFEVER_REPORTLOADFAIL=0), offline.

laura's and rafael's games (2026-12-24 17:01 to 17:05) closed four times on the resynchronisation's copy of the host's game:
the game's log says "Loading game from file MPFever resync", then "While getting JoiningFuture: type = class
std::length_error, what = vector too long", and the game is gone. Their reports said "after a crash of the game" and nothing
else: which load failed, on which savegame and with which error had to be read in the log. The report's head (report.txt and
the issue) now says "Load failed: the game could not load 'MPFever resync' (std::length_error: vector too long) at <time>: the
resynchronisation's copy of the host's game (the file is wanted: MPFever keeps it as reports\\failed-resync-<time>.sav on
that PC, see the launcher's log)".
  - Reporter.LoadFailure reads a log's text: the last such line, the savegame of the last "Loading game from file" before it;
  - LoadFailureNow reads the end of the game's log, then of the previous run's (stdout-previous.txt), files shared with the game;
  - ReportSummary adds the line (MPFEVER_REPORTLOADFAIL=0: none); nothing else of the report changes;
  - the selftest (MPFever.exe --selftest, SelfTest.RunLoadFail0914) runs it on the lines of those reports;
  - the same reading done here in Python on the same lines.
The failed copy set aside and the autosave to host: tests/test_resyncfail0914.py (S1). Not done in 0.9.14: hosting an
autosave from the Host tab (the plan's S2).
Run: python tests/test_reportloadfail0914.py
"""
import os
import re
import sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
fails = []


def check(cond, name, got=""):
    print(("ok   " if cond else "FAIL ") + name + (f" ({got})" if got != "" and not cond else ""))
    if not cond:
        fails.append(name)


def read(*p):
    return open(os.path.join(ROOT, *p), encoding="utf-8-sig").read().replace("\r\n", "\n")


rep, share, st = read("launcher", "Reporter.cs"), read("launcher", "ReportShare.cs"), read("launcher", "SelfTest.cs")
m = re.search(r"public static string LoadFailure\(string log\)\n        \{.*?\n        \}\n", rep, re.S)
lf = m.group(0) if m else ""
check(m is not None, "Reporter.LoadFailure found")
check('const string mark = "While getting JoiningFuture:";' in lf and "log.LastIndexOf(mark, StringComparison.Ordinal)" in lf, "the last 'While getting JoiningFuture' line of the log")
check('const string from = "Loading game from file ";' in lf and "log.LastIndexOf(from, at, StringComparison.Ordinal)" in lf, "the savegame: the last 'Loading game from file' before it")
check('save.StartsWith("MPFever resync", StringComparison.Ordinal)' in lf and "the file is wanted" in lf, "the resynchronisation's copy is named as such, its file asked for")
check("if (what.Length > 200)" in lf and "if (save.Length > 120)" in lf, "a long text is cut")
m = re.search(r"public static string LoadFailureNow\(\)\n        \{.*?\n        \}\n", rep, re.S)
now = m.group(0) if m else ""
check("FileShare.ReadWrite" in now and "fs.Length - (8L << 20)" in now, "LoadFailureNow: the end of the file (8 MB), shared with the running game")
check(now.find("LoadFailure(Tail(GameLog()))") > 0 and now.find("LoadFailure(Tail(GameLog()))") < now.find('"stdout-previous.txt"') and "(the game's previous run)" in now,
      "  the game's log, then the previous run's, said as such")
i = share.index("string ReportSummary(bool crashed, string forWhom = null)")
body = share[i:share.index("\n        }\n", i)]
check('if (Environment.GetEnvironmentVariable("MPFEVER_REPORTLOADFAIL") != "0")' in body
      and 'try { var lf = Reporter.LoadFailureNow(); if (lf != null) sb.AppendLine("Load failed: " + lf); } catch { }' in body,
      "ReportSummary: the line 'Load failed: ...' (MPFEVER_REPORTLOADFAIL=0: none), an error there never stops the report")
check(body.index("Reporter.LoadFailureNow()") < body.index('sb.AppendLine("Report made "') and body.count("sb.AppendLine(") == 9, "  before the report's last line; the 8 lines of before and this one", body.count("sb.AppendLine("))
check("ok &= RunLoadFail0914();" in st and "static bool RunLoadFail0914()" in st and st.count("Reporter.LoadFailure(") >= 6, "the selftest runs it on the reports' lines")


# the same reading in Python
def load_failure(log):
    at = log.rfind("While getting JoiningFuture:")
    if at < 0:
        return None
    what = log[at + len("While getting JoiningFuture:"):].split("\n")[0].strip()
    mm = re.match(r"^type = (?:class |struct )?(.*?), what = (.*)$", what)
    if mm:
        what = mm.group(1).strip() + ": " + mm.group(2).strip()
    line = log[log.rfind("\n", 0, at) + 1:at]
    stamp = re.match(r"^\[(\d{4}-\d\d-\d\d \d\d:\d\d:\d\dZ?)", line)
    f = log.rfind("Loading game from file ", 0, at)
    save = log[f + len("Loading game from file "):].split("\n")[0].strip() if f >= 0 else None
    return ("the game could not load " + ("'" + save + "'" if save else "a savegame") + " (" + what + ")" + (" at " + stamp.group(1) if stamp else "")
            + (": the resynchronisation's copy of the host's game (the file is wanted: MPFever keeps it as reports\\failed-resync-<time>.sav on that PC, see the launcher's log)" if save and save.startswith("MPFever resync") else ""))


LOG = ("[2026-12-24 16:03:07Z - MESSAGE  - Load Game Pool 2 - Main           ]  Loading game from file MPFever resync\n"
       "[2026-12-24 16:03:07Z - VERBOSE  - Main Thread      - Main           ]  Preloading savegame successful\n"
       "[2026-12-24 16:03:10Z - WARNING  - Main Thread      - Main           ]  While getting JoiningFuture: type = class std::length_error, what = vector too long\n")
want = "the game could not load 'MPFever resync' (std::length_error: vector too long) at 2026-12-24 16:03:10Z: the resynchronisation's copy of the host's game (the file is wanted: MPFever keeps it as reports\\failed-resync-<time>.sav on that PC, see the launcher's log)"
check(load_failure(LOG) == want, "the lines of #666: the savegame, the error, the time, the resynchronisation's copy", load_failure(LOG))
check(('"the game could not load " + (string.IsNullOrEmpty(save) ? "a savegame" : "\'" + save + "\'") + " (" + what + ")"') in lf
      and '": the resynchronisation\'s copy of the host\'s game (the file is wanted: MPFever keeps it as reports\\\\failed-resync-<time>.sav on that PC, see the launcher\'s log)"' in lf, "  the launcher writes the same words")
check(load_failure(LOG.replace("While getting JoiningFuture", "Normal shutdown")) is None, "a log without the failure: no line")

chg = read("docs", "CHANGELOG.txt")
check("MPFEVER_REPORTLOADFAIL=0" in chg[:chg.index("0.9.13 - ")], "the changelog of 0.9.14 names it")

print(f"\n{len(fails)} failure(s)" if fails else "\nall passed")
sys.exit(1 if fails else 0)
