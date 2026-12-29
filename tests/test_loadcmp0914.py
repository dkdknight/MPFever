"""Offline test of #678's false "the games loaded the savegame differently" (0.9.14; launcher/MainForm.cs LoadSplitProven,
LoadSplitShown, LoadSplitSame, OnLoadSplit).

#678 (2026-12-26, Erdzengel's host and marce, 0.9.13, 134 mods). At 22:10 the host went back to the game's main menu and loaded
its savegame "Multiplayer" again through the game's own Load menu, with the session open; its game was ready at 22:15:36, at
game time 21016400, while marce's game went on at 21020800. The launcher's log, at the next check:
    (diagnostic) loadDigest: Erdzengel=105082/2169065497 | marce#1=104915/1675933612
    MPFever: the games loaded the savegame differently (...). Personal mods of this load: ...
A measure is "<the load's first step>/<digest>": 105082 (21016400 / 200) is the host's own reload, 104915 the session's load on
marce's game. Two different loads were compared as two worlds of one load, marce's personal mods were blamed and turned off for
the session. After the resynchronisation that followed, the message came a second time ("personal mods of this load: none")
though that check found the games identical: no new "(diagnostic) loadDigest" line was logged, the games still showed the same
two measures, the load before's.

Now (L2) only measures of the same load are compared: other first steps, no message and no personal mod turned off; and (L3)
measures already told in the session are not told again, nor counted as told, so that a real split of the new load still is.
MPFEVER_LOADCMPOLD=1: both as before. (L1 of the plan, the launcher noticing that the host's game left the session, is not in
this change.)

Part 1 models the two rules on #678's values; part 2 checks the sources. The launcher's self-test (RunLoadCmp0914) runs the real
functions.
Run: python tests/test_loadcmp0914.py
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


# ---- part 1: the rules
def proven(vals, cmp_old=False):
    vals = [v.strip().strip('"') for v in vals]
    if len(set(vals)) < 2:
        return False
    if not all(re.match(r"^\d+/\d+$", v) for v in vals):
        return False
    return cmp_old or len({v.split("/")[0] for v in vals}) == 1


class Host:
    """What the host's launcher tells over a session's checks (OnSyncHash and OnLoadSplit, for the load split only)."""

    def __init__(self, cmp_old=False):
        self.cmp_old, self.told, self.shown, self.messages = cmp_old, False, None, 0

    def check(self, measures):
        """measures: {player: loadDigest}"""
        names = sorted(measures)
        if not proven([measures[n] for n in names], self.cmp_old) or self.told:
            return
        shown = "|".join(n + "=" + measures[n] for n in names)
        if not self.cmp_old and self.shown and shown == self.shown:
            return
        self.shown, self.told = shown, True
        self.messages += 1

    def reload(self):
        self.told = False


N678 = {"Erdzengel": "105082/2169065497", "marce#1": "104915/1675933612"}
h = Host(cmp_old=True)
h.check(N678)
check(h.messages == 1, "repro #678: as before, the host's own reload against the session's load is told as a load split")
h.reload()
h.check(N678)
check(h.messages == 2, "  and told again after the resynchronisation, on the same two measures")
h = Host()
h.check(N678)
h.reload()
h.check(N678)
check(h.messages == 0, "fix (L2): measures of two different loads are not compared: no message, no personal mod turned off")

# a real split (#648: lukas and Philipp): told once per load, and again when the next load parts again
S1 = {"lukas": "274619/4086880949", "Philipp#1": "274619/4122356283"}
S2 = {"lukas": "275900/4086881111", "Philipp#1": "275900/4122350000"}
h = Host()
h.check(S1)
h.check(S1)
check(h.messages == 1, "a real split of one load (#648): told once, as before")
h.reload()
h.check(S1)
check(h.messages == 1 and not h.told, "fix (L3): the same measures shown again after the reload (the load before's): not told again")
h.check(S2)
check(h.messages == 2, "  the new load's own measures part: told, as before")
h.reload()
h.check({"lukas": "277000/5", "Philipp#1": "277000/5"})
check(h.messages == 2, "  a load that made the same world: nothing")
check(not proven(["274619/1", "off"]) and not proven(["absent", "off"]) and not proven(["274619/1", "274619/1"]), "0.9.12's rule kept: no measure, or the same, proves nothing")
check(proven(["274619/1", "274619/2", "274619/1"]) and not proven(["274619/1", "274619/2", "274700/2"]), "three games: every measure must be of the same load")

# ---- part 2: the sources
mf = read("launcher", "MainForm.cs")
st = read("launcher", "SelfTest.cs")
br = read("mod", "mpfever_1", "content", "mpfever_bridge.script.lua")

m = re.search(r"internal static bool LoadSplitProven\(IEnumerable<string> shown\)\n        \{(.*?)\n        \}", mf, re.S)
body = m.group(1) if m else ""
check(r'if (!vals.All(v => System.Text.RegularExpressions.Regex.IsMatch(v, @"^\d+/\d+$"))) return false;' in body, "LoadSplitProven: every value a measure, as since 0.9.12")
check('return Environment.GetEnvironmentVariable("MPFEVER_LOADCMPOLD") == "1" || vals.Select(v => v.Substring(0, v.IndexOf(\'/\'))).Distinct().Count() == 1;' in body,
      "  and of the same load (the first step), unless MPFEVER_LOADCMPOLD=1")
check('return step .. "/" .. dg' in br, "the bridge's measure is still <first step>/<digest>")
m = re.search(r"void OnLoadSplit\(List<string> names, Dictionary<string, Dictionary<object, object>> got\)\n        \{(.*?)\n        \}\n", mf, re.S)
body = m.group(1) if m else ""
i_told, i_same, i_set = body.find("if (loadSplitTold) return;"), body.find("if (LoadSplitSame(shown, loadSplitShown)) return;"), body.find("loadSplitTold = true;")
check(0 <= i_told < i_same < i_set and "string shown = LoadSplitShown(names, got);" in body and "loadSplitShown = shown;" in body,
      "OnLoadSplit: measures already told are left before anything is told or counted")
check('Environment.GetEnvironmentVariable("MPFEVER_LOADCMPOLD") != "1" && !string.IsNullOrEmpty(told) && shown == told;' in mf, "LoadSplitSame, with the same switch")
check("planAddsOff = false; planDropsOff = false; loadSplitShown = null;" in mf, "forgotten with the session (a savegame hosted again is a new load)")
check("loadSplitTold = false;   // ((0.9.8, #502) told again after this load, see OnLoadSplit)" in mf, "a resynchronisation still lets the new load's split be told")
check("ok &= RunLoadCmp0914();" in st and "static bool RunLoadCmp0914()" in st, "launcher self-test RunLoadCmp0914 registered")

print(f"\n{len(fails)} failure(s)" if fails else "\nall passed")
sys.exit(1 if fails else 0)
