"""Offline test of #645 / #648 (0.9.12): a mod of the savegame turned off by one player for themselves.

Reports #645 and #648 (lukas's host and Philipp, 302 mods, two evenings): Philipp had the savegame's mod grid_build_menu as a
personal mod turned off; his launcher wrote "drop grid_build_menu" into every load's plan, his game made another world at every
load (loadDigest 274619/4086880949 on lukas's game, 274619/4122356283 on Philipp's), every new vehicle took another number there
and the games were reloaded about every 5 minutes. The fallback of 0.9.8 (#502, planaddsoff) takes the players' ADDED mods away
only, so each reload parted again.
The change: once the loads are proven apart (LoadSplitProven) and a game's personal mods name a mod left out ("-name",
LoadSplitDrops), the host says so and sends "plandropsoff"; from then on a player's plan loses the "drop" lines of the mods that
PC has (PlanWithoutDrops, Mods.Dir): the savegame's mod is loaded again at the next resynchronisation of the session. A mod the
PC does not have stays left out, the "add" lines are untouched, the choice on the Multiplayer page is not changed.
MPFEVER_NOPERSONALOFF=1: told only, as in 0.9.11.
This file reads the wiring; the behaviour is MPFever.exe --selftest's RunPersonalOff0912 (run by run_all.py --exe).
Run: python tests/test_personaloff0912.py
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
bad = 0


def check(what, ok):
    global bad
    print(("ok    " if ok else "FAIL  ") + what)
    if not ok:
        bad += 1


mf = (ROOT / "launcher" / "MainForm.cs").read_text(encoding="utf-8-sig").replace("\r\n", "\n")
st = (ROOT / "launcher" / "SelfTest.cs").read_text(encoding="utf-8-sig").replace("\r\n", "\n")
mods = (ROOT / "launcher" / "Mods.cs").read_text(encoding="utf-8-sig").replace("\r\n", "\n")

m = re.search(r"void OnLoadSplit\(List<string> names, Dictionary<string, Dictionary<object, object>> got\)\n        \{(.*?)\n        \}\n", mf, re.S)
body = m.group(1) if m else ""
check("the host: a mod left out of a game's load is seen (LoadSplitDrops) unless MPFEVER_NOPERSONALOFF=1",
      'if (LoadSplitDrops(names, mods) && Environment.GetEnvironmentVariable("MPFEVER_NOPERSONALOFF") != "1")' in body)
check("  the players are told to load it again (plandropsoff)", 'HostSend(Msg.Make("plandropsoff", hostName ?? "", ' in body and "planDropsOff = true;" in body)
check("  and it is said in the chat and the log", body.count("HostChat(\"info\", \"MPFever\", back);") == 1 and "Log.Warn(back);" in body)
check("  the added mods' fallback of 0.9.8 is still there", 'HostSend(Msg.Make("planaddsoff", hostName ?? "", "{}"));' in body)
check("a player: the message sets the flag unless MPFEVER_NOPERSONALOFF=1",
      __import__("re").search(r'if \(m\.Kind == "plandropsoff"\)\s*\{\s*if \(Environment\.GetEnvironmentVariable\("MPFEVER_NOPERSONALOFF"\) != "1"\) planDropsOff = true;', mf) is not None)
m = re.search(r"var plan = Mods\.LoadPlan\(lobbyMods\);(.*?)File\.WriteAllText\(Path\.Combine\(game\.Dir, \"load_mods\.txt\"\), plan\);", mf, re.S)
seg = m.group(1) if m else ""
check("the plan written for the load loses the drops of the mods this PC has",
      "if (planDropsOff)" in seg and "PlanWithoutDrops(plan, id => Mods.Dir(id) != null, backIds)" in seg and "plan = pd;" in seg)
check("  after the added mods' half, before the file is written", seg.find("PlanWithoutAdds(plan)") != -1 and seg.find("PlanWithoutAdds(plan)") < seg.find("PlanWithoutDrops(plan"))
check("the flag is forgotten with the session (with planAddsOff)", "planAddsOff = false; planDropsOff = false;" in mf)
check("Mods.Dir answers whether this PC has a mod", "public static string Dir(string id)" in mods)
m = re.search(r"internal static string PlanWithoutDrops\(string plan, Func<string, bool> installed, List<string> back = null\)\n        \{(.*?)\n        \}\n", mf, re.S)
pw = m.group(1) if m else ""
check("PlanWithoutDrops touches the drop lines only", 'l.StartsWith("drop\\t")' in pw and '"add' not in pw)
# the rule that must stay (docs/REGRESSIONS.md): a personal mod is not compared with the host's; LoadPlan is unchanged
check("LoadPlan still leaves a personal mod out (the behaviour that stays, until the loads are proven apart)",
      'if (personal && !IsMine(e.Id)) lines.Add("drop\\t" + e.Id);' in mods)
check("the self-test runs it", "ok &= RunPersonalOff0912();" in st and "static bool RunPersonalOff0912()" in st)

print("PASS" if bad == 0 else f"FAILED ({bad})")
sys.exit(1 if bad else 0)
