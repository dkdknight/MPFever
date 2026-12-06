"""Offline test (0.9.8, #557): a mod of the host's game installed while the player's game ran makes MPFever restart that game and
join again before the host's game is loaded (switch MPFEVER_NEWMODRESTART).

JanBl joined a game of 93 mods. The join review's Mod Hub installed the missing ones while his game ran; his next join loaded the
host's game with them and the game stopped: "ProgramManager: Couldn't find program", program
'just_more_weather_1::/rendering/programs/color.prog' (a mod's rendering programs are read once, when the game starts).
The decisions (Mods.NoteLaunch / NewSinceLaunch / Compare "restartnew", MainForm.NewModsAction) are run by MPFever.exe --selftest
(RunNewModRestart098). This test checks that they are wired where the host's game could be loaded, and shown in the menu:
  - the mods are noted when the game starts (GameLink.Launch), not for a dedicated server;
  - the host's mods compared (SetHostMods), « Join the game » (joinready) and the host's game received (StopIfModsDiffer)
    all ask RestartForNewMods first;
  - the game closed by that restart is started again and the host joined again, not left with MPFever closing (menuGame.Exited);
  - the join review is not « clear » while a mod waits for that restart;
  - the menu lists such a mod among the mods to fix, with its own label.
Run: python tests/test_newmodrestart098.py
"""
import os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")


def read(*p):
    return open(os.path.join(ROOT, *p), encoding="utf-8").read().replace("\r\n", "\n")


core = read("launcher", "Core.cs")
mods = read("launcher", "Mods.cs")
main = read("launcher", "MainForm.cs")
menu = read("mod", "mpfever_1", "content", "mpfever_menu.lua")
fails = []


def check(cond, name):
    print(("ok   " if cond else "FAIL ") + name)
    if not cond:
        fails.append(name)


def body(src, start, end):
    i = src.index(start)
    return src[i:src.index(end, i + len(start))]


launch = body(core, "public void Launch(string gameDir)", "proc = Process.Start(psi);")
check("if (!Server) Mods.NoteLaunch();" in launch, "the mods noted as the game starts (not for a dedicated server)")
check('Environment.GetEnvironmentVariable("MPFEVER_NEWMODRESTART") != "0"' in mods, "switch MPFEVER_NEWMODRESTART")
cmp = body(mods, "public static Check Compare(string hostList, bool isHost)", "c.View = string.Join")
check('else if (personal == "" && NewSinceLaunch(e.Id)) { here = "restartnew"; c.Restart.Add(e.Name); }' in cmp,
      "Compare: a mod installed since the start is « restartnew », listed to restart for")
check(cmp.index('here = "restart";') < cmp.index('here = "restartnew"') < cmp.index('here = "notfound"'),
      "  after the moved-out old copy, before « not found »")

shm = body(main, "void SetHostMods(string mods, Client client, string name)", "string lastHostDlcs = null;")
check('if (c.Restart.Count > 0) RestartForNewMods("lobby");' in shm, "the host's mods compared: restart asked")
jr = body(main, 'else if (cmd == "joinready")', 'else if (cmd == "dlcstore")')
check(jr.index('if (RestartForNewMods("join")) return;') < jr.index("go();"), "« Join the game »: restart asked before the host sends its game")
smd = body(main, "bool StopIfModsDiffer(GameLink game)", "new Thread(() =>")
check('if (menuMode && !game.InGame && RestartForNewMods("load")) return true;' in smd, "the host's game received: not loaded, restart asked")
ex = body(main, "menuGame.Exited += () =>", "LeaveOnGameExit();")
check("var again = restartJoin;" in ex and "RelaunchAndJoin(again)" in ex and ex.index("RelaunchAndJoin(again)") < ex.index("return;"),
      "the game closed for that restart: started again and the host joined again, MPFever not closed")
rfn = body(main, "bool RestartForNewMods(string where)", "void RelaunchAndJoin(string addr)")
check("if (!menuMode || ServerMode || autotest || hostGame != null" in rfn, "  only a player in the main menu (no host, no server, no autotest)")
check("restartJoin = addr;" in rfn and "menuGame.Kill();" in rfn and "EndSession(" in rfn, "  the session ends, the game is closed")
check("Mods.NewModRestartOn()" in rfn, "  the switch read")
rj = body(main, "void RelaunchAndJoin(string addr)", "/// <summary>")
check("menuGame.Launch(gameDir);" in rj and 'OnMenuRequest("join", addr, menuGame.Name)' in rj, "RelaunchAndJoin: the game started again, the same host joined")
jrc = body(main, "bool JoinReviewClear()", "bool dlcs =")
check("c.Restart.Count == 0" in jrc, "the join review is not clear while a mod waits for the restart")

check('elseif m.here == "restartnew" then m.state = "restartnew"' in menu, "menu: « restartnew » read")
check('m.state == "restartnew" or m.state == "bad") and 1' in menu, "menu: among the mods to fix")
check('restartnew = { T("installé pendant que le jeu tournait", "installed while the game was running"), "warning" },' in menu, "menu: its label")
check('elseif m.state == "restartnew" then why = ' in menu, "menu: what MPFever does about it")

print(f"\n{len(fails)} failure(s)" if fails else "\nall passed")
sys.exit(1 if fails else 0)
