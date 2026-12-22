"""Offline test of #647 (0.9.12): a false "the games loaded the savegame differently" alarm.

Reports #647 (Ren and romol, no mods, 45 minutes in sync after it), also #583, #638, #644: one game's check carried loadDigest
"off" (no native_load.txt) and the other's "absent" (the file not written for this load yet). Both mean "no value" (K.loadDigestAt
of the bridge), but the launcher took the two texts for two worlds: the chat said the games would keep resyncing, and the players'
own personal mods were left out of the next loads (planaddsoff) for nothing.
The change: OnLoadSplit is called only when every game's loadDigest is a measure ("step/digest") and the measures differ
(MainForm.LoadSplitProven). MPFEVER_LOADCHKSTRICT=1: any two different texts, as before.
This file reads the wiring; the behaviour is MPFever.exe --selftest's RunLoadChk0912 (run by run_all.py --exe).
Run: python tests/test_loadchk0912.py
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
bridge = (ROOT / "mod" / "mpfever_1" / "content" / "mpfever_bridge.script.lua").read_text(encoding="utf-8")

m = re.search(r'if \(diag\.Any\(d => DiffKey\(d\) == "loadDigest"\)(.*?)try \{ OnLoadSplit\(names, got\); \}', mf, re.S)
check("the alarm is behind LoadSplitProven, fed with every game's loadDigest",
      m is not None and "LoadSplitProven(names.Select(" in m.group(1) and 'TryGetValue("loadDigest"' in m.group(1))
check("MPFEVER_LOADSPLIT=0 still turns the alarm off", m is not None and '"MPFEVER_LOADSPLIT") != "0"' in m.group(1))
check("OnLoadSplit has that one caller", mf.count("OnLoadSplit(names, got)") == 1)
m = re.search(r"internal static bool LoadSplitProven\(IEnumerable<string> shown\)\n        \{(.*?)\n        \}", mf, re.S)
body = m.group(1) if m else ""
check("LoadSplitProven: fewer than two different texts is never an alarm", "Distinct().Count() < 2) return false" in body)
check("  every value must be a measure (step/digest)", r'vals.All(v => System.Text.RegularExpressions.Regex.IsMatch(v, @"^\d+/\d+$"))' in body)
check("  MPFEVER_LOADCHKSTRICT=1: as before", 'GetEnvironmentVariable("MPFEVER_LOADCHKSTRICT") == "1") return true' in body)
# the bridge's values are still the ones the launcher knows
check('the bridge still answers "off", "absent" or step/digest',
      'return "off" end' in bridge and 'then return "absent" end' in bridge and 'return step .. "/" .. dg' in bridge)
check("loadDigest stays a diagnostic part (never a reason to reload)", mf.count('"loadDigest", "loadMods"') >= 2)
check("the self-test runs it", "ok &= RunLoadChk0912();" in st and "static bool RunLoadChk0912()" in st)

print("PASS" if bad == 0 else f"FAILED ({bad})")
sys.exit(1 if bad else 0)
