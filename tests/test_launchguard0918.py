"""Test of #683's fix (0.9.18, launcher/LaunchGuard.cs: Steam started before the game, a game already running said first).

Maxe, 2026-12-27 15:27: Steam was not running; the game started it and closed with code 53, Steam started the game again by
itself, the player started it once more from MPFever, and the second copy stopped (0xC0000409). The two decisions
(LaunchGuard.StartSteamFirst, AskFirst) run in the selftest (SelfTest.RunLaunchGuard0918); here: both ways a player starts the
game go through them, and the tests and the server do not.
Run: python tests/test_launchguard0918.py
"""
import os, sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
rd = lambda n: open(os.path.join(ROOT, "launcher", n), encoding="utf-8").read().replace("\r\n", "\n")
main, lg, st = rd("MainForm.cs"), rd("LaunchGuard.cs"), rd("SelfTest.cs")
fails = []


def check(cond, name):
    print(("ok   " if cond else "FAIL ") + name)
    if not cond:
        fails.append(name)


btn = main[main.index("void LaunchFromButton()"):]
btn = btn[:btn.index("\n        }\n")]
check("StartMenuModeChecked();" in btn, "the start button goes through the checks")
fin = main[main.index("void InitFinish()"):]
fin = fin[:fin.index("if (autotest)\n            {\n                Guard(StartLocalTest)")]
check("StartMenuModeChecked(); return;" in fin and "if (MenuModeDefault && !autotest)" in fin, "so does the start by itself; the autotests and the server do not")
check(main.count("StartMenuMode();") == 0, "no other way to start it for the menu")
chk = lg[lg.index("void StartMenuModeChecked()"):]
check(chk.index("LaunchGuard.AskFirst(") < chk.index("LaunchGuard.StartSteamFirst("), "the game already running is said first")
check("MessageBoxDefaultButton.Button2" in chk and "waitingLaunch = true;" in chk[:chk.index("return;", chk.index("answer != DialogResult.Yes"))],
      "  no is the answer proposed, and the start button comes back")
check('"MPFEVER_ONEGAME"' in chk and '"MPFEVER_STEAMFIRST"' in chk, "both have their switch")
after = chk[chk.index("new Thread("):]
check(after.count("StartMenuMode();") == 1 and "catch (Exception e)" in after[:after.index("BeginInvoke")], "whatever Steam does, the game is started after the wait, as before")
check("LaunchGuard.StartSteam(90)" in chk, "a minute and a half at most")
check("RunLaunchGuard0918" in st, "the decisions run in the selftest")

print(f"\n{len(fails)} failure(s)" if fails else "\nall passed")
sys.exit(1 if fails else 0)
