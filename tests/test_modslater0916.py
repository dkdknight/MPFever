"""Offline test of the launcher's freeze before the game starts (0.9.16; launcher/MainForm.cs, launcher/Mods.cs).

Domi (Domenik, Discord, 2026-12-29): the window did not answer for 7 minutes, from "DLCs of the game on this PC" to "game
started". StartMenuMode writes the menu's state before it starts the game, and that state holds this player's personal mods:
every file of every installed mod was read there, on the window's thread, at every start of MPFever. Now they are read on a
thread of their own and kept in mpfever_mods.txt from one start to the next (what the file does: MPFever.exe --selftest,
RunKnownMods0916). MPFEVER_MODSLATER=0 / MPFEVER_MODSKNOWN=0: as before. Run: python tests/test_modslater0916.py
"""
import json
import os
import sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")


def read(*p):
    return open(os.path.join(ROOT, *p), encoding="utf-8-sig").read().replace("\r\n", "\n")


mf, mods, st = read("launcher", "MainForm.cs"), read("launcher", "Mods.cs"), read("launcher", "SelfTest.cs")
fails = []


def check(cond, name):
    print(("ok   " if cond else "FAIL ") + name)
    if not cond:
        fails.append(name)


def method(src, head):
    s = src[src.index(head):]
    return s[:s.index("\n        }\n")]


sm = method(mf, "        void StartMenuMode()")
check("MenuStatus();" in sm and sm.index("MenuStatus();") < sm.index("menuGame.Launch(gameDir)"), "the menu's state is written before the game starts")
sv = method(mf, "        string SafeMineView()")
later = sv[sv.index('if (Environment.GetEnvironmentVariable("MPFEVER_MODSLATER") != "0")'):sv.index("return Mods.MineViewKnown();")]
check("new Thread(ReadMine) { IsBackground = true" in later and "MineView()" not in later and "ReadMods" not in later,
      "  the mods are read on a thread of their own, the state says what is known")
check("Interlocked.CompareExchange(ref mineReading, 1, 0) == 0" in later, "  one reading at a time")
check("mineView = Mods.MineView();" in sv[sv.index("return Mods.MineViewKnown();"):], "  MPFEVER_MODSLATER=0: read there, as before")
rm = method(mf, "        void ReadMine()")
check(rm.index("mineRead = true;") < rm.index("Interlocked.Exchange(ref mineReading, 0);") < rm.index("MenuStatus();"),
      "  the menu written again once they are read, and no second reading started by it")
check(mf.count("Mods.MineView()") == 1 and "Mods.ReadMods(" in rm and mf.count("Mods.ReadMods(") == 1, "nobody else reads every mod in the window")
kn = method(mods, "        public static string MineViewKnown()")
check(not any(w in kn for w in ("Info(", "Stamp(", "Scan(", "File.", "Directory.", "IsMine(")), "MineViewKnown never looks at the disk")
rd = method(mods, "        public static int ReadMods(Action<int, int> step)")
check(rd.count("Stamp(") == 1, "each mod's files listed once per reading (three times before)")
check('"MPFever " + MainForm.Version' in mods and 'Environment.GetEnvironmentVariable("MPFEVER_MODSKNOWN") != "0"' in mods, "the file belongs to one version of MPFever; MPFEVER_MODSKNOWN=0: none")
check("ok &= RunKnownMods0916();" in st, "the self-test runs the file's checks")
lang = json.dumps(json.loads(read("launcher", "lang.json")), ensure_ascii=False)
for k in ("Reading your mods in the background ({0} of {1}): you can play.", "Installed mods read in the background: {0} in {1} s."):
    check(k in mf and k in lang, "translated: " + k)
print(f"\n{len(fails)} failure(s)" if fails else "\nall passed")
sys.exit(1 if fails else 0)
