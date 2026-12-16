"""Offline test of the guard on `newworld_save` (dedicated server, a world made by the server).

The launcher of a dedicated server tells its own game to save the generated world under the world's name (newworld_save, Server.cs
NewWorldWatch). Relayed from a player, the same message would make every game overwrite a savegame of the player's choosing, so:
  - "newworld_save" is a host-only kind: from a player it is dropped and never passed on (MainForm.HostOnlyKinds);
  - the interface script acts on it only in a dedicated server's game (C.SERVER, MPFEVER_SERVER=1), and says so when it ignores it.
Run: python tests/test_newworldsave_guard.py
"""
import os
import re
import sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")


def read(*p):
    return open(os.path.join(ROOT, *p), encoding="utf-8").read().replace("\r\n", "\n")


fails = []


def check(cond, name):
    print(("ok   " if cond else "FAIL ") + name)
    if not cond:
        fails.append(name)


mf = read("launcher", "MainForm.cs")
ho = mf[mf.index("static readonly HashSet<string> HostOnlyKinds"):]
ho = ho[:ho.index("};")]
check('"newworld_save"' in ho, "newworld_save is a host-only kind (dropped when a player sends it)")
check(mf.index("HostOnlyKinds.Contains(m.Kind)") < mf.index("switch (m.Kind)", mf.index("void OnHostMessage(Msg m, Peer from)")),
      "  and it is checked before the host passes a message on")

sv = read("launcher", "Server.cs")
check('hostGame.ToGame(Msg.Make("newworld_save"' in sv, "the server's launcher still sends it to its own game (not through a peer)")

ui = read("mod", "mpfever_1", "content", "mpfever_ui.script.lua")
i = ui.index('elseif kind == "newworld_save" then')
branch = ui[i:ui.index("elseif kind == \"notiftest\"", i)]
check(re.search(r"if C\.SERVER then\s+local okn, errn = pcall\(newWorldSave", branch) is not None,
      "the interface script saves the world only when C.SERVER is set")
check("newworld_save ignored" in branch and "else" in branch, "  and logs that it ignored it otherwise")
check('C.SERVER = os.getenv("MPFEVER_SERVER") == "1"' in read("mod", "mpfever_1", "content", "mpfever_common.lua"),
      "C.SERVER is MPFEVER_SERVER=1")

print()
print("all passed" if not fails else "%d FAILED" % len(fails))
sys.exit(1 if fails else 0)
