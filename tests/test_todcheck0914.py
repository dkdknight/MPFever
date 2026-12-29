"""Offline test of the time-of-day false alarm (0.9.14, #666; launcher/MainForm.cs DiagnosticParts / NeverLocalParts,
TodDiagnostic, DiagSignature, OnSyncHash).

#666 (2026-12-24, laura's host and rafael, 0.9.13), launcher log at 13:51:51:
    !!! OUT OF SYNC #1099 (time 36348600): 1 difference(s)
        timeOfDay: laura=49910 | rafael#4=49911
    !!! OUT OF SYNC #1100 (time 36358800): 1 difference(s)
        timeOfDay: laura=49920 | rafael#4=49921
    === Resynchronisation #6 with the host's game (difference: timeOfDay) ===
A player had chosen the calendar's "Local" mode: each game then shows the time of its own PC, and the two clocks were one second
apart. The launcher took the time of day for a state of the game: a part that differs at two checks in a row reloads every game
(110 MB sent here). The time of day is a diagnostic part now: logged once, never a reason to reload, never "a local measure"
after a reload. The sky that follows the game's time stays compared by the calendar's own state ("script:gametime").
MPFEVER_TODCHECK=1: a reason to reload, as before.

Part 1 models the launcher's decision on #666's checks; part 2 checks the sources. The launcher's self-test (RunTodCheck0914) runs
the real functions.
Run: python tests/test_todcheck0914.py
"""
import os
import re
import sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
fails = []


def check(cond, name):
    print(("ok   " if cond else "FAIL ") + name)
    if not cond:
        fails.append(name)


def read(*p):
    return open(os.path.join(ROOT, *p), encoding="utf-8-sig").read().replace("\r\n", "\n")


# ---- part 1: the decision (OnSyncHash and CheckResync, for parts that are not the simulation's slow drift): a part that is not
# a diagnostic one and differs at two of its checks in a row reloads the games; a diagnostic part is logged when its line changes
DIAG_BEFORE = {"buildIds", "personsDigest", "stepsDigest", "industriesDigest", "loadDigest", "loadMods"}


def diagnostic_parts(tod_check):
    return DIAG_BEFORE if tod_check == "1" else DIAG_BEFORE | {"timeOfDay"}


def session(checks, tod_check=None):
    """checks: [{part: {player: value}}] -> (reloads, the checks that reloaded, diagnostic lines logged)"""
    diag_parts = diagnostic_parts(tod_check)
    streak, reloads, at, logged, last = {}, 0, [], [], ""
    for n, parts in enumerate(checks):
        diffs = [k for k in sorted(parts) if len(set(parts[k].values())) > 1]
        diag = [k for k in diffs if k in diag_parts]
        sig = ";".join(k if k == "timeOfDay" else k + repr(sorted(parts[k].items())) for k in diag)
        if sig != last:
            logged += diag
        last = sig
        pending = [k for k in diffs if k not in diag_parts]
        for k in parts:
            streak[k] = streak.get(k, 0) + 1 if k in pending else 0
        if streak and max(streak.values()) >= 2:
            reloads += 1
            at.append(n)
            streak = {}
    return reloads, at, logged


def clocks(n, extra=None):
    """n checks 10 s apart, laura's clock one second behind rafael's (the values of #666's checks 1099 and 1100 first)."""
    out = []
    for i in range(n):
        parts = {"timeOfDay": {"laura": 49910 + 10 * i, "rafael#4": 49911 + 10 * i}, "vehicles": {"laura": "a1", "rafael#4": "a1"},
                 "script:gametime": {"laura": "g", "rafael#4": "g"}}
        parts.update((extra or {}).get(i, {}))
        out.append(parts)
    return out


reloads, at, logged = session(clocks(12), tod_check="1")
check(reloads >= 1 and at[0] == 1, "repro #666: as before, the second check with two clocks reloads the games (and again every two checks: %d in 12)" % reloads)
reloads, at, logged = session(clocks(12))
check(reloads == 0, "fix: two clocks one second apart never reload the games")
check(logged == ["timeOfDay"], "  the difference is logged once, not at every check")
reloads, at, logged = session(clocks(12, {4: {"script:gametime": {"laura": "g", "rafael#4": "h"}}, 5: {"script:gametime": {"laura": "g", "rafael#4": "h"}}}))
check(reloads == 1 and at == [5], "  the calendar's own state apart at two checks: reloaded as before")
reloads, at, logged = session(clocks(12, {7: {"vehicles": {"laura": "a1", "rafael#4": "a2"}}}))
check(reloads == 0, "  a part apart at one check only: no reload, as before")
same = [{"timeOfDay": {"laura": 100 + i, "rafael#4": 100 + i}} for i in range(6)]
check(session(same) == (0, [], []) and session(same, "1") == (0, [], []), "the same time of day on every game (the game's own calendar): nothing said, either way")

# ---- part 2: the sources
mf = read("launcher", "MainForm.cs")
st = read("launcher", "SelfTest.cs")
br = read("mod", "mpfever_1", "content", "mpfever_bridge.script.lua")

d = re.search(r'static readonly HashSet<string> DiagnosticParts = new HashSet<string> \{([^}]*)\};', mf)
nl = re.search(r'static readonly HashSet<string> NeverLocalParts = new HashSet<string> \{([^}]*)\};', mf)
check(d is not None and '"timeOfDay"' in d.group(1), "launcher: the time of day is a diagnostic part (logged only)")
check(nl is not None and '"timeOfDay"' in nl.group(1), "  never a local measure after a reload")
check(all('"%s"' % k in d.group(1) for k in DIAG_BEFORE), "  the other diagnostic parts as before")
sw = 'internal static readonly bool TodIsDiagnostic = TodDiagnostic(DiagnosticParts, NeverLocalParts, Environment.GetEnvironmentVariable("MPFEVER_TODCHECK"));'
check(sw in mf and d.start() < mf.index(sw) and nl.start() < mf.index(sw), "switch MPFEVER_TODCHECK, read after both lists are made")
td = mf[mf.index("internal static bool TodDiagnostic(HashSet<string> diagnostic, HashSet<string> neverLocal, string todCheck)"):]
td = td[:td.index("\n        }\n")]
check('if (todCheck != "1") return diagnostic.Contains("timeOfDay");' in td and 'diagnostic.Remove("timeOfDay");' in td and 'neverLocal.Remove("timeOfDay");' in td,
      "  \"1\" takes it out of both lists: a reason to reload, as before")
o = mf[mf.index("void OnSyncHash(Msg m)"):]
o = o[:o.index("\n        }\n")]
check("string diagNow = DiagSignature(diag);" in o and 'if (diagNow != lastDiagDiffs) foreach (var d in diag) Log.Dim("    (diagnostic) " + d);' in o,
      "OnSyncHash: the diagnostic lines logged when their signature changes")
check('internal static string DiagSignature(IEnumerable<string> diag) => string.Join(";", diag.Select(d => DiffKey(d) == "timeOfDay" ? "timeOfDay" : d));' in mf,
      "  the time of day counts by its name alone (two clocks: other values at every check)")
check("parts.timeOfDay = gt.timeOfDaySec" in br, "bridge: the time of day still measured (for the log)")
check('gametime = "::/game_mechanics/game_time/game_time.gs",' in br, "  the calendar's own state still a part of the checks (script:gametime)")
check("ok &= RunTodCheck0914();" in st and "static bool RunTodCheck0914()" in st, "launcher self-test RunTodCheck0914 registered")

print(f"\n{len(fails)} failure(s)" if fails else "\nall passed")
sys.exit(1 if fails else 0)
