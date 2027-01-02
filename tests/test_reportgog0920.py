"""Offline test (0.9.20, #723): the report of a player whose main menu has no Multiplayer card says why.

Jaakrhail's report (GOG, 2027-01-01) held three launcher logs: the game's own log was not in it (GOG's and Epic's copies keep it in
%APPDATA%\\Transport Fever 3) nor the session's native.log, left out because no map had been loaded (no mod.log).
The functions run in the launcher's self-test (RunReportGog0920); here: that they are used, and that the self-test runs.
Run: python tests/test_reportgog0920.py
"""
import pathlib, sys

L = pathlib.Path(__file__).resolve().parent.parent / "launcher"
rp = (L / "Reporter.cs").read_text(encoding="utf-8-sig").replace("\r\n", "\n")
st = (L / "SelfTest.cs").read_text(encoding="utf-8-sig").replace("\r\n", "\n")
fails = []


def check(cond, name):
    print(("ok   " if cond else "FAIL ") + name)
    if not cond:
        fails.append(name)


d = rp[rp.index("CrashDumpDirs()"):]
d = d[:d.index("\n        }\n")]
check("var other = OtherStoresDump();" in d and "if (other != null) list.Add(other);" in d, "the game's logs are looked for in the other stores' folder too")
check('"Transport Fever 3", "crash_dump"' in rp and "SpecialFolder.ApplicationData" in rp, "  %APPDATA%\\Transport Fever 3\\crash_dump")
check('File.Exists(Path.Combine(d, "mod.log")) || NativeOnly(d)' in rp, "a session whose game never came to a map is taken")
check('"MPFEVER_REPORTAPPDATA"' in rp and '"MPFEVER_REPORTNATIVEONLY"' in rp, "a switch for each")
check(rp.count("0x6b226695") == 2 and 'case "6b226695": return "GOG";' in rp, "GOG's 40464 is named in the report and in the lobby")
check("ok &= RunReportGog0920();" in st and "Reporter.OtherStoresDump(root)" in st, "the self-test runs them")
print("all ok" if not fails else "FAILED: %d" % len(fails))
sys.exit(1 if fails else 0)
